---
title: "Encrypt entries on disk"
description: "Encrypt disk cache entries with an encryption key your app supplies, and understand what that protects."
group: Guides
order: 5
---

<a id="main-content"></a>
<a id="keep-cached-data-unreadable-without-your-encryption-key"></a>

# Encrypt entries on disk

Encrypt entries when cached data must stay unreadable without a key that your app holds. Pass an encryption key to `DiskStorageEngine` and every entry file is encrypted at the application layer.

The samples on this page use these declarations:

```swift
#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif
import SwiftStash

struct Account: Codable, Sendable {
    let balance: Int
}

enum AccountKey: String, CacheKey {
    case current
}
```

## Turn encryption on

Nothing on disk reveals which cache keys exist, their values, or their entry metadata. SwiftStash never creates or stores the encryption key. Your app decides how to create it, protect it, and when to rotate it.

Every `DiskStorageEngine` initializer takes an optional `encryptionKey`. The encryption key must be at least 256 bits long. A shorter one stops the process, in debug and release builds alike, so a weak encryption key can't ship unnoticed.

Pass the encryption key when you create the engine. This sample makes a new one. Your app loads the same one at each launch, as the [Keychain sample](#sample-code-store-an-encryption-key-in-the-keychain) does.

```swift
let encryptionKey = SymmetricKey(size: .bits256)

let storage = DiskStorageEngine(
    directory: "accounts",
    keyType: AccountKey.self,
    serializer: JsonDiskStorageSerializer<Account>(),
    options: [.atomic, .completeFileProtection],
    encryptionKey: encryptionKey
)
let cache = Cache(storageEngine: storage)
```

Encryption works with any serializer. Without an encryption key, the engine stores entries unencrypted. On Linux, `SymmetricKey` comes from [swift-crypto](https://github.com/apple/swift-crypto), which SwiftStash doesn't re-export. Add it to your package for the platforms without CryptoKit, with a version range that overlaps SwiftStash's, and import it in place of CryptoKit, as the declarations above do.

```swift title="Package.swift"
.product(
    name: "Crypto",
    package: "swift-crypto",
    condition: .when(platforms: [.linux, .openbsd, .wasi])
)
```

## What gets encrypted

- **Values:** each value is sealed with AES-256-GCM after the serializer converts it to bytes.
- **Cache keys and entry metadata:** the entry header, which holds the cache key and the creation, last-access, and expiration dates, access count, and cost, is sealed separately. It's padded to a multiple of 256 bytes, so its size reveals the cache key's length only in 256-byte steps.
- **Filenames:** each entry file is named with an HMAC-SHA256 of its cache key. Without the encryption key, nobody can confirm a cache key is stored by hashing a guess.

Every sealed region is authenticated and bound to its entry file's name. Within a directory, the engine never returns a value from a modified entry file, or from regions moved between entry files. It deletes those files instead. An entry file's name depends only on its cache key and the encryption key, so this doesn't cover files moved between directories that use the same encryption key, as the threat model explains.

Reads stay fast. The first use of a cache decrypts only entry headers, and values are decrypted on first use. With the LRU policy, a read usually re-seals only the entry header. When that fails, such as after the system purged the entry file, the cache serializes and encrypts the value again to store the whole entry.

## Threat model

Encryption protects data at rest:

- **Forensic extraction.** Under the default file protection class, files stay readable once a device has been unlocked after boot, including by forensic extraction tools. Encrypted entry files remain unreadable without your encryption key.
- **Platforms without sandbox encryption.** On Linux, the operating system doesn't guarantee encryption at rest.
- **Audit requirements.** Compliance frameworks such as OWASP MASVS-STORAGE and PCI DSS, and internal security audits, often require application-layer encryption of data at rest, whatever the operating system provides.

It doesn't protect against:

- **A compromised running process.** Code running inside your app can read the encryption key, the cache, and its decrypted values in memory.
- **The Keychain on a jailbroken device.** An attacker who can read the Keychain can read the encryption key stored in it.
- **Rollback.** An attacker can replace an entry file with an older copy that the same encryption key sealed. The cache then returns the older value and entry metadata. Because the entry header and the value are sealed separately, an attacker can also pair an older sealed value with the file's current entry header, so an older value can be returned with newer dates, such as a later expiration.
- **Files copied between directories.** When two directories use the same encryption key, an attacker can copy an entry file from one to the other. The cache there loads it as its own entry for the same cache key, such as another user's profile. Use a separate encryption key for each directory to prevent this.
- **Sizes, counts, and dates.** Value sizes and the number of entries remain visible on disk. The file system's dates reveal roughly when each entry was created and, with the LRU policy, last accessed.

## Recommended practices

- **Use a random 256-bit encryption key.** Create it with `SymmetricKey(size: .bits256)`. Don't derive it from a password or reuse an encryption key that protects other data.
- **Use a separate encryption key for each directory,** such as one directory and one encryption key per user. An entry file is then valid only in the directory it was written to.
- **Combine encryption with `.completeFileProtection`.** Pass it in the engine's `options` so iOS also encrypts entry files with a file-protection key that's unavailable while the device is locked.
- **Expect misses while the device is locked.** With `.completeFileProtection`, entry files can't be opened while the device is locked. The engine leaves them in place, and the cache treats their entries as missing: a read returns `nil` and forgets the entry until the cache is next created. A cache first used while the device is locked starts without them. Create the cache after the device is unlocked when background work needs its entries.
- **Store the encryption key in the Keychain,** with an accessibility class that keeps it on this device, such as `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.

## Changing or deleting the encryption key

The engine deletes any entry file it can't decrypt, and never migrates one. So:

- **Rotating the encryption key empties the cache.** Entry files sealed with the previous encryption key are deleted when the cache directory is scanned, so there's nothing to migrate, but you must release the old cache first, as shown below.
- **Omitting the encryption key empties the cache.** An engine created without an encryption key deletes the encrypted entry files it finds. An engine created with one deletes plaintext entry files, including files written before you turned encryption on.
- **Deleting the encryption key crypto-shreds the cache.** Once the encryption key is gone, no one can read the entry files. For example, on logout, delete the encryption key, then call `clear()` on the cache to release its entries from memory and remove the files, and release the cache.

### Release the old cache first

Creating an engine for a directory stops the process while another engine with a different encryption key still uses that directory. Assigning a new cache over the old one does exactly that, because Swift creates the new cache before it releases the old one:

```swift
typealias Storage = DiskStorageEngine<AccountKey, Account, JsonDiskStorageSerializer<Account>>

func makeStorage(encryptionKey: SymmetricKey) -> Storage {
    DiskStorageEngine(
        directory: "accounts",
        keyType: AccountKey.self,
        serializer: JsonDiskStorageSerializer<Account>(),
        encryptionKey: encryptionKey
    )
}

func replaceOverOldCache(newEncryptionKey: SymmetricKey) {
    var cache = Cache(storageEngine: makeStorage(encryptionKey: SymmetricKey(size: .bits256)))
    // Stops the process: the old cache is still alive when the new engine is created.
    cache = Cache(storageEngine: makeStorage(encryptionKey: newEncryptionKey))
    _ = cache
}
```

The most dependable solution is a new directory for each encryption key, so the two engines never meet. Call `clear()` on the old cache to remove its files.

To keep the directory, store the cache in a property, release every reference to the old cache, then create the new one:

```swift
actor Session {
    private var cache: Cache<Storage>?

    func replaceCache(encryptionKey: SymmetricKey) async {
        await cache?.clear()
        cache = nil
        cache = Cache(storageEngine: makeStorage(encryptionKey: encryptionKey))
    }
}
```

Don't do this with a local variable: the compiler can remove the assignment of `nil`, and the old cache is then still alive when the new engine is created.

Work in progress also keeps the old cache alive. A call to `value(for:expiresAfter:orFetch:)` holds the cache until its fetch ends, even when its caller is cancelled, so wait for those calls to return before you create the new cache.

If you can't be sure the old cache is gone, such as when a user logs out during a request, use a new directory.

## A complete program

This program makes a new encryption key at each run, so the engine deletes the entries of the previous run.

<!-- include: Examples/encrypted-disk-cache/Sources/EncryptedDiskCacheExample/main.swift -->

## Sample code: store an encryption key in the Keychain

> **Sample code, not API.** SwiftStash doesn't include this type. Adapt it to your security team's policy, for example Secure Enclave wrapping, biometric gating, or a server-derived encryption key.

This sample works on Apple platforms. It loads the cache's encryption key from the Keychain and creates it on first use. The `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` accessibility class means the encryption key never leaves this device, and is unavailable while the device is locked. While the device is locked, `encryptionKey()` throws instead of returning the encryption key; treat that as a signal not to create the cache.

On macOS, the sample uses the data protection keychain, which requires an entitlement: turn on the Keychain Sharing capability and sign the app. Without it, as in a command-line tool, `encryptionKey()` throws a `KeychainError` with the status `errSecMissingEntitlement` (-34018).

<!-- separate example -->

```swift
import CryptoKit
import Foundation
import Security

/// Sample code: loads the cache's encryption key from the Keychain, creating it on first use.
enum CacheEncryptionKeyStore {
    struct KeychainError: Error {
        let status: OSStatus
    }

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.example.app.cache-encryption-key",
            kSecAttrAccount as String: "SwiftStash",
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    static func encryptionKey() throws -> SymmetricKey {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }

        let encryptionKey = SymmetricKey(size: .bits256)
        var item = query
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = encryptionKey.withUnsafeBytes { Data($0) }
        let addStatus = SecItemAdd(item as CFDictionary, nil)
        if addStatus == errSecDuplicateItem {
            // Another caller stored an encryption key first; use theirs.
            return try self.encryptionKey()
        }
        guard addStatus == errSecSuccess else {
            throw KeychainError(status: addStatus)
        }
        return encryptionKey
    }

    /// Makes every entry encrypted with this encryption key permanently unreadable.
    static func deleteEncryptionKey() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}
```

Pass `try CacheEncryptionKeyStore.encryptionKey()` as the `encryptionKey` of the engine.
