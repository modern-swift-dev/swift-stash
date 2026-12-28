import Foundation
import SwiftStash
import Testing

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// A key compared byte by byte, so canonically equivalent strings make unequal keys.
private struct ExactKey: CacheKey {
    let stringValue: String

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.stringValue.utf8.elementsEqual(rhs.stringValue.utf8)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(Array(stringValue.utf8))
    }
}

/// A key that ignores case, so strings with different entry file names make equal keys.
private struct CaseInsensitiveKey: CacheKey {
    let stringValue: String

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.stringValue.lowercased() == rhs.stringValue.lowercased()
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(stringValue.lowercased())
    }
}

/// Cache keys whose equality differs from that of their entry files' names.
struct CacheKeyEqualityTests {
    private let clock = ManualClock(now: Date(timeIntervalSince1970: 1_746_364_519))
    private let directories = TestDirectories()
    private let encryptionKey = SymmetricKey(size: .bits256)
    private let composed = ExactKey(stringValue: "caf\u{E9}")
    private let decomposed = ExactKey(stringValue: "cafe\u{301}")

    private func makeCache<KeyType: CacheKey>(
        _ directory: String,
        encrypted: Bool
    ) -> Cache<DiskStorageEngine<KeyType, String, TextDiskStorageSerializer>> {
        Cache(
            policy: .lru(threshold: 300),
            storageEngine: DiskStorageEngine(
                directory: directory,
                keyType: KeyType.self,
                serializer: TextDiskStorageSerializer(),
                encryptionKey: encrypted ? encryptionKey : nil
            ),
            clock: clock
        )
    }

    @Test(arguments: [false, true]) func `unequal keys sharing a file never return each other's value`(encrypted: Bool) async {
        let directory = directories.make("TestSharedEntryFile")
        let cache: Cache<DiskStorageEngine<ExactKey, String, TextDiskStorageSerializer>> = makeCache(directory, encrypted: encrypted)
        await cache.add("composed", for: composed)
        await cache.add("decomposed", for: decomposed)

        await cache.unloadValues()

        #expect(await cache[composed] == nil)
        #expect(await cache[decomposed] == "decomposed")
        let reloaded: Cache<DiskStorageEngine<ExactKey, String, TextDiskStorageSerializer>> = makeCache(directory, encrypted: encrypted)
        #expect(await reloaded[decomposed] == "decomposed")
    }

    @Test(arguments: [false, true]) func `a persisted read does not claim the value of a key sharing its file`(encrypted: Bool) async {
        let directory = directories.make("TestSharedEntryFileRead")
        let cache: Cache<DiskStorageEngine<ExactKey, String, TextDiskStorageSerializer>> = makeCache(directory, encrypted: encrypted)
        await cache.add("composed", for: composed)
        await cache.add("decomposed", for: decomposed)
        clock.advance(by: 100)
        #expect(await cache[composed] == "composed")

        await cache.unloadValues()

        #expect(await cache[decomposed] == nil)
        #expect(await cache[composed] == "composed")
    }

    @Test(arguments: [false, true]) func `equal keys with different strings share an entry`(encrypted: Bool) async {
        let directory = directories.make("TestEqualKeys")
        var cache: Cache<DiskStorageEngine<CaseInsensitiveKey, String, TextDiskStorageSerializer>> = makeCache(directory, encrypted: encrypted)
        await cache.add("value", for: CaseInsensitiveKey(stringValue: "KEY"))
        clock.advance(by: 100)
        await cache.unloadValues()
        #expect(await cache[CaseInsensitiveKey(stringValue: "key")] == "value")

        cache = makeCache(directory, encrypted: encrypted)
        #expect(await cache[CaseInsensitiveKey(stringValue: "key")] == "value")
        #expect(await cache.count == 1)
    }

    @Test(arguments: [false, true]) func `keys are spelled as in their entries`(encrypted: Bool) async {
        let cache: Cache<DiskStorageEngine<CaseInsensitiveKey, String, TextDiskStorageSerializer>> = makeCache(directories.make("TestKeySpelling"), encrypted: encrypted)
        await cache.add("old", for: CaseInsensitiveKey(stringValue: "KEY"))
        await cache.add("new", for: CaseInsensitiveKey(stringValue: "key"))

        #expect(await cache.keys().map(\.stringValue) == ["key"])
        #expect(await cache.entry(for: CaseInsensitiveKey(stringValue: "KEY"))?.key.stringValue == "key")
    }
}
