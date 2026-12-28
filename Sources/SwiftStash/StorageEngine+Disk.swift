import Foundation

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

#if canImport(os)
    import os
#endif

private let diskStorageWritingOptions: Data.WritingOptions = [.atomic]

/// A file-system-backed implementation of ``StorageEngine``.
///
/// The engine serializes each entry with `Serializer` and writes it as a separate
/// file in a named directory below the app cache directory, or in a directory at a URL you
/// choose. Each file holds a small metadata header followed by the serialized value,
/// unencoded. The engine creates its directory when it is initialized. Below the app cache
/// directory, apps store entries under their bundle identifier; processes without one, such
/// as command-line tools, use their process name.
///
/// Use one live cache per directory, and share that ``Cache`` where you need its entries. A cache
/// doesn't notice changes another cache makes to its directory, so two caches using one directory
/// can lose each other's new entries, return outdated values, or bring back removed entries.
///
/// Creating an engine for a directory that a live engine with another key type, value type,
/// serializer type, or encryption key uses stops the process, since each would delete the other's
/// entry files as unreadable. The engine doesn't detect a second engine with the same
/// configuration, or one whose serializer has the same type but other settings, such as another
/// text encoding. Engines with such serializers also delete or misread each other's entries.
///
/// Pass an encryption key to encrypt every entry file, including its cache key and entry
/// metadata, with AES-256-GCM, and to name each file with a keyed hash of its cache key.
/// SwiftStash doesn't create or store encryption keys; the app supplies its own.
///
/// ## Writing options
///
/// By default, the engine writes files atomically. Options you pass to an initializer replace that
/// default, so keep `.atomic` among them. Without it, a write that's interrupted can leave part of a
/// value, which serializers for text or raw bytes accept as a whole one.
///
/// `.withoutOverwriting` can't be combined with `.atomic`; creating an engine with both stops the
/// process. With `.withoutOverwriting`, replacing an entry whose file exists doesn't store the new value.
/// The cache keeps that value in memory only and deletes the file, so it stores the replacement
/// after that. The access dates of LRU reads aren't stored either, and values read since the cache was
/// created can stay in memory when it unloads values.
///
/// Example:
/// ```swift
/// let engine = DiskStorageEngine(
///     directory: "myCache",
///     keyType: MyKey.self,
///     serializer: JsonDiskStorageSerializer<MyType>()
/// )
/// ```
public final class DiskStorageEngine<KeyType: CacheKey, StoredType: Sendable, Serializer: DiskStorageSerializer>: StorageEngine where StoredType == Serializer.SerializedType {

    /// The writing options
    private let writingOptions: Data.WritingOptions

    /// Names entry files and encodes, decodes, and updates their contents
    private let format: EntryFileFormat

    /// The directory
    private let directory: URL

    /// The Serializer type
    private let serializer: Serializer

    /// The files known to hold each key's entries, including legacy spellings of equivalent keys
    /// and files that couldn't be deleted.
    private var entryFiles: [KeyType: Set<URL>] = [:]

    /// Entry files that couldn't be read, so their keys are unknown, with the next one to try again
    /// last. One with a legacy name can hold an entry for any key.
    private var unreadFiles: [URL] = []

    /// The keys removed or replaced while ``unreadFiles`` wasn't empty, whose entries in those files are outdated
    private var outdatedKeys: Set<KeyType> = []

    /// The file holding each key's newest entry, which isn't the canonical file only when migrating it failed.
    private var currentFiles: [KeyType: URL] = [:]
    private var hasLoaded = false

    /// The path this engine claimed in ``DirectoryRegistry``
    private let claimedPath: String

    /// Creates an engine that stores entries in a named directory below the app cache directory.
    ///
    /// The named directory is created if it doesn't already exist.
    ///
    /// - Parameters:
    ///   - directory: The name of the directory below the app cache directory.
    ///   - serializer: The serializer used to convert stored values to and from data.
    ///   - encryptionKey: An encryption key of at least 256 bits that encrypts each entry file and
    ///     makes its name unguessable, or `nil`, the default, to store entries unencrypted. The engine
    ///     deletes entry files it can't decrypt, including files written with another encryption key
    ///     or without one. See [Encrypting entries on disk](https://modern-swift-dev.github.io/docs/swift-stash/documentation/encrypting-entries-on-disk/).
    public convenience init(
        directory: String,
        serializer: Serializer,
        encryptionKey: SymmetricKey? = nil
    ) where KeyType == String {
        self.init(directory: directory, serializer: serializer, options: diskStorageWritingOptions, encryptionKey: encryptionKey)
    }

    /// Creates an engine for a typed key that stores entries in a named cache directory.
    ///
    /// The named directory is created if it doesn't already exist.
    ///
    /// - Parameters:
    ///   - directory: The name of the directory below the app cache directory.
    ///   - keyType: The key type used by this engine.
    ///   - serializer: The serializer used to convert stored values to and from data.
    ///   - encryptionKey: An encryption key of at least 256 bits that encrypts each entry file and
    ///     makes its name unguessable, or `nil`, the default, to store entries unencrypted. The engine
    ///     deletes entry files it can't decrypt, including files written with another encryption key
    ///     or without one. See [Encrypting entries on disk](https://modern-swift-dev.github.io/docs/swift-stash/documentation/encrypting-entries-on-disk/).
    public convenience init(
        directory: String,
        keyType _: KeyType.Type,
        serializer: Serializer,
        encryptionKey: SymmetricKey? = nil
    ) {
        self.init(directory: directory, serializer: serializer, options: diskStorageWritingOptions, encryptionKey: encryptionKey)
    }

    /// Creates an engine for a typed key that stores entries in a named cache directory, with
    /// options for its file writes.
    ///
    /// The named directory is created if it doesn't already exist.
    ///
    /// - Parameters:
    ///   - directory: The name of the directory below the app cache directory.
    ///   - keyType: The key type used by this engine.
    ///   - serializer: The serializer used to convert stored values to and from data.
    ///   - options: Options passed to file writes, including writes that migrate legacy filenames.
    ///     They replace the default, `.atomic`, so include it with other options, as in
    ///     `[.atomic, .completeFileProtection]`. See <doc:DiskStorageEngine#Writing-options>.
    ///   - encryptionKey: An encryption key of at least 256 bits that encrypts each entry file and
    ///     makes its name unguessable, or `nil`, the default, to store entries unencrypted. The engine
    ///     deletes entry files it can't decrypt, including files written with another encryption key
    ///     or without one. See [Encrypting entries on disk](https://modern-swift-dev.github.io/docs/swift-stash/documentation/encrypting-entries-on-disk/).
    public convenience init(
        directory: String,
        keyType _: KeyType.Type,
        serializer: Serializer,
        options: Data.WritingOptions,
        encryptionKey: SymmetricKey? = nil
    ) {
        self.init(directory: directory, serializer: serializer, options: options, encryptionKey: encryptionKey)
    }

    /// Creates an engine that stores entries in a named directory below the app cache directory.
    ///
    /// The named directory is created if it doesn't already exist.
    ///
    /// - Parameters:
    ///   - directory: The name of the directory below the app cache directory.
    ///   - serializer: The serializer used to convert stored values to and from data.
    ///   - options: Options passed to file writes, including writes that migrate legacy filenames.
    ///     They replace the default, `.atomic`, so include it with other options, as in
    ///     `[.atomic, .completeFileProtection]`. See <doc:DiskStorageEngine#Writing-options>.
    ///   - encryptionKey: An encryption key of at least 256 bits that encrypts each entry file and
    ///     makes its name unguessable, or `nil`, the default, to store entries unencrypted. The engine
    ///     deletes entry files it can't decrypt, including files written with another encryption key
    ///     or without one. See [Encrypting entries on disk](https://modern-swift-dev.github.io/docs/swift-stash/documentation/encrypting-entries-on-disk/).
    public convenience init(
        directory: String,
        serializer: Serializer,
        options: Data.WritingOptions,
        encryptionKey: SymmetricKey? = nil
    ) {
        self.init(
            directory: URL.swiftStashCacheDirectory.appendingPathComponent(directory),
            keyType: KeyType.self,
            serializer: serializer,
            options: options,
            encryptionKey: encryptionKey
        )
    }

    /// Creates an engine that stores entries in a directory at any location.
    ///
    /// Use this initializer to keep entries outside the app cache directory, for example in
    /// Application Support, where the system doesn't purge them, or in an app group container.
    /// Device backups include such directories unless you set `isExcludedFromBackup` on them. Set
    /// it again after the directory is recreated, since a new directory doesn't keep the setting.
    /// The directory is created if it doesn't already exist. The engine doesn't coordinate with
    /// other processes, so don't let an app and its extensions use one directory at the same time.
    ///
    /// - Parameters:
    ///   - directory: The file URL of the directory that holds the entry files.
    ///   - keyType: The key type used by this engine.
    ///   - serializer: The serializer used to convert stored values to and from data.
    ///   - options: Options passed to file writes, including writes that migrate legacy filenames.
    ///     They replace the default, `.atomic`, so include it with other options, as in
    ///     `[.atomic, .completeFileProtection]`. See <doc:DiskStorageEngine#Writing-options>.
    ///   - encryptionKey: An encryption key of at least 256 bits that encrypts each entry file and
    ///     makes its name unguessable, or `nil`, the default, to store entries unencrypted. The engine
    ///     deletes entry files it can't decrypt, including files written with another encryption key
    ///     or without one. See [Encrypting entries on disk](https://modern-swift-dev.github.io/docs/swift-stash/documentation/encrypting-entries-on-disk/).
    public init(
        directory: URL,
        keyType _: KeyType.Type,
        serializer: Serializer,
        options: Data.WritingOptions = [.atomic],
        encryptionKey: SymmetricKey? = nil
    ) {
        if let encryptionKey {
            precondition(encryptionKey.bitCount >= 256, "The encryption key must be at least 256 bits long")
        }
        precondition(
            !options.isSuperset(of: [.atomic, .withoutOverwriting]),
            "The writing options .atomic and .withoutOverwriting can't be combined"
        )
        self.directory = directory
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        writingOptions = options
        self.serializer = serializer
        format = EntryFileFormat(encryptionKey: encryptionKey)
        claimedPath = self.directory.standardizedFileURL.resolvingSymlinksInPath().path
        let configuration = DiskStorageConfiguration(
            keyType: ObjectIdentifier(KeyType.self),
            valueType: ObjectIdentifier(StoredType.self),
            serializerType: ObjectIdentifier(Serializer.self),
            fileNameProbe: format.fileName(for: "")
        )
        precondition(
            DirectoryRegistry.shared.claim(claimedPath, for: configuration),
            "Another DiskStorageEngine with a different key type, value type, serializer, or encryption key uses \(claimedPath); engines sharing a directory delete each other's entries"
        )
    }

    deinit {
        DirectoryRegistry.shared.release(claimedPath)
    }

    /// Loads decodable cache-entry files from the storage directory.
    ///
    /// Files that cannot be decrypted, decoded, or deserialized are removed on a best-effort
    /// basis. Files that cannot be read, such as protected files while the device is locked,
    /// are skipped and left in place. If the directory cannot be listed, this method
    /// logs the error and returns an empty array. A cache loads its entries only once, so it
    /// then doesn't see the stored entries until a new cache is created.
    /// Equivalent keys are merged by newest creation date, then last-access date.
    /// Legacy filenames and files in the JSON format of earlier releases are migrated when
    /// writing succeeds; failed migrations retain their source files.
    ///
    /// - Returns: Entries successfully read and deserialized from files with the
    ///   `cache_entry` extension. Their order is unspecified.
    public func load() -> [CacheEntry<KeyType, StoredType>] {
        scan().compactMap { key, header in
            loadValue(for: key).map { CacheEntry(metadata: header.metadata(for: key), value: $0) }
        }
    }

    /// Loads the metadata of the stored entries by reading only each file's header.
    ///
    /// Files are merged and migrated as in ``load()``, but values aren't read or deserialized.
    ///
    /// - Returns: The metadata of the entries stored in files with the `cache_entry` extension.
    public func loadMetadata() -> [CacheEntryMetadata<KeyType>]? {
        scan().map { key, header in header.metadata(for: key) }
    }

    /// Reads and deserializes the value stored for a key.
    ///
    /// A file that can't be decrypted, decoded, or deserialized is removed. A file that can't be
    /// read, such as a protected file while the device is locked, is left in place, and so is a
    /// file that holds the entry of another key.
    ///
    /// - Parameter key: The key of the entry whose value to load.
    /// - Returns: The stored value, or `nil` when it's missing or can't be read.
    public func loadValue(for key: KeyType) -> StoredType? {
        if !hasLoaded {
            _ = scan()
        }
        let url = currentFiles[key] ?? entryFileURL(for: key)
        let data: Data
        do {
            let file = try format.decodeFile(at: url)
            guard holds(key, in: file.header) else {
                return nil
            }
            data = file.value
        } catch {
            log(error)
            if isDamaged(error) {
                delete(forKey: key)
            }
            return nil
        }
        do {
            if let value = try serializer.deserialize(data) {
                return value
            }
        } catch {
            log(error)
        }
        delete(forKey: key)
        return nil
    }

    /// Removes the file associated with an entry's key.
    ///
    /// A file that can't be removed is handled as in ``delete(forKey:)``.
    ///
    /// - Parameter entry: The entry whose key identifies the file to remove.
    public func delete(_ entry: CacheEntry<KeyType, StoredType>) {
        delete(forKey: entry.key)
    }

    /// Removes the files associated with a key.
    ///
    /// Failures to remove the files are logged, and removing them is tried again the next time the
    /// key is removed or replaced. A file with a legacy name that couldn't be read when the entries were
    /// loaded is also removed once it can be read, when this or another key is next removed or added.
    ///
    /// - Parameter key: The key whose files to remove.
    public func delete(forKey key: KeyType) {
        if !hasLoaded {
            _ = scan()
        }
        let files = (entryFiles[key] ?? []).union([entryFileURL(for: key)])
        currentFiles.removeValue(forKey: key)
        let remaining = files.filter { !removeFile(at: $0) }
        entryFiles[key] = remaining.isEmpty ? nil : remaining
        removeOutdatedFiles(replacedBy: key)
    }

    /// Serializes and writes an entry to the storage directory.
    ///
    /// The entry's key, creation date, last-access date, access count, expiration date, cost, and serialized value are written.
    /// Writes use the configured options; the default is atomic replacement.
    ///
    /// - Parameter entry: The entry to serialize and persist.
    /// - Returns: `true` if serialization, encoding, and writing succeed; otherwise, `false`.
    @discardableResult public func persist(_ entry: CacheEntry<KeyType, StoredType>) -> Bool {
        if !hasLoaded {
            _ = scan()
        }
        do {
            let url = entryFileURL(for: entry.key)
            let header = EntryHeader(metadata: entry.metadata)
            let diskData = try format.encode(header: header, value: serializer.serialize(entry.value), for: url)
            try write(diskData, to: url)
            currentFiles[entry.key] = url
            removeLegacyFiles(for: entry.key, keeping: url)
            removeOutdatedFiles(replacedBy: entry.key)
            return true
        } catch {
            log(error)
            return false
        }
    }

    /// Writes an entry's updated metadata over the header of its file, leaving the value untouched.
    ///
    /// An encrypted entry header is re-sealed with a fresh nonce. When the new header doesn't fit
    /// in the space reserved for it, the file is rewritten around its existing value bytes, or its
    /// sealed value, without serializing the value again. In-place updates aren't atomic; a file
    /// damaged by an interrupted update is removed when it's next loaded.
    ///
    /// - Parameter metadata: The updated metadata of a stored entry.
    /// - Returns: `true` when the metadata was written; `false` when the entry's file is missing,
    ///   can't be updated, or holds the entry of another key, or the writing options include
    ///   `withoutOverwriting`.
    @discardableResult public func persistMetadata(_ metadata: CacheEntryMetadata<KeyType>) -> Bool {
        if !hasLoaded {
            _ = scan()
        }
        guard !writingOptions.contains(.withoutOverwriting) else {
            return false
        }
        let header = EntryHeader(metadata: metadata)
        let url = entryFileURL(for: metadata.key)
        let currentURL = currentFiles[metadata.key] ?? url
        do {
            guard try holds(metadata.key, in: format.readHeader(of: currentURL).header) else {
                return false
            }
            if try format.overwriteHeader(of: currentURL, with: header) {
                return true
            }
            try write(format.encode(header: header, keepingValueOf: currentURL, for: url), to: url)
            currentFiles[metadata.key] = url
            removeLegacyFiles(for: metadata.key, keeping: url)
            return true
        } catch {
            log(error)
            return false
        }
    }

    /// Removes every entry file in the storage directory, and temporary files left by writes
    /// that were interrupted, such as when the process was stopped.
    ///
    /// Other directory contents are left in place. Failures to list the directory or remove individual files
    /// are logged.
    public func clear() {
        currentFiles.removeAll()
        let files = fileNames().filter(isEntryFileOrTemporaryFileName).map { directory.appendingPathComponent($0) }
        // The files already known can be removed even when the directory can't be listed.
        let knownFiles = entryFiles.values.reduce(into: Set(unreadFiles)) { $0.formUnion($1) }
        let remaining = knownFiles.union(files).filter { !removeFile(at: $0) }
        entryFiles = entryFiles.mapValues { $0.intersection(remaining) }.filter { !$0.value.isEmpty }
        unreadFiles.removeAll { !remaining.contains($0) }
    }

    /// The names of the files in the storage directory, or none when it can't be listed.
    ///
    /// Listing by name keeps file URLs comparable with ``entryFileURL(for:)``. Listing URLs can
    /// resolve symbolic links in the directory's path, such as /var to /private/var, and the
    /// canonical file would then look like a legacy alias of itself and be deleted.
    private func fileNames() -> [String] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: directory.path)
        } catch {
            log(error)
            return []
        }
    }

    /// Removes a file, logging a failure.
    ///
    /// - Returns: Whether the file no longer exists.
    private func removeFile(at url: URL) -> Bool {
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            if (error as? CocoaError)?.code == .fileNoSuchFile {
                return true
            }
            log(error)
            return false
        }
    }

    /// Reads the headers of the files that couldn't be read before, and removes the files whose keys
    /// have been removed or replaced since.
    ///
    /// This stops at the first file that still can't be read, since the others usually can't either,
    /// as while the device is locked. The next call starts with another file.
    private func removeOutdatedFiles(replacedBy key: KeyType) {
        guard !unreadFiles.isEmpty else {
            return
        }
        outdatedKeys.insert(key)
        while let file = unreadFiles.popLast() {
            let header: EntryHeader
            do {
                header = try format.readHeader(of: file).header
            } catch {
                if isDamaged(error) {
                    _ = removeFile(at: file)
                } else if (error as? CocoaError)?.code != .fileReadNoSuchFile {
                    // Still unreadable files were logged when the engine loaded its entries.
                    unreadFiles.insert(file, at: 0)
                    return
                }
                continue
            }
            // A file written since then holds its key's current entry.
            guard let fileKey = KeyType(stringValue: header.key), currentFiles[fileKey] != file else {
                continue
            }
            if !outdatedKeys.contains(fileKey) || !removeFile(at: file) {
                entryFiles[fileKey, default: []].insert(file)
            }
        }
        outdatedKeys.removeAll()
    }

    /// Writes an entry file, first recreating the storage directory if it has been removed, as
    /// when the system purges caches to free space.
    private func write(_ data: Data, to url: URL) throws {
        do {
            try writeOnce(data, to: url)
        } catch {
            guard !FileManager.default.fileExists(atPath: directory.path) else {
                throw error
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try writeOnce(data, to: url)
        }
    }

    /// Writes an entry file with the writing options.
    ///
    /// Atomic writes go through a temporary file in the storage directory, where ``clear()`` finds
    /// it if the write is interrupted. Foundation's own temporary files can be in another
    /// directory, as in sandboxed apps, or have a name that doesn't tell what they hold, as on Linux.
    private func writeOnce(_ data: Data, to url: URL) throws {
        guard writingOptions.contains(.atomic) else {
            try data.write(to: url, options: writingOptions)
            return
        }
        let temporaryURL = directory.appendingPathComponent(temporaryFileName(for: url.lastPathComponent))
        do {
            try data.write(to: temporaryURL, options: writingOptions.subtracting(.atomic))
            guard rename(temporaryURL.path, url.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    /// The canonical entry file of a key.
    private func entryFileURL(for key: KeyType) -> URL {
        directory.appendingPathComponent(format.fileName(for: key.stringValue))
    }

    /// Whether an entry file's header belongs to a key. Unequal keys with canonically equivalent
    /// string values share a file, which holds the entry persisted last.
    private func holds(_ key: KeyType, in header: EntryHeader) -> Bool {
        KeyType(stringValue: header.key) == key
    }

    private func removeLegacyFiles(for key: KeyType, keeping url: URL) {
        var remaining: Set<URL> = [url]
        for file in entryFiles[key] ?? [] where file != url && !removeFile(at: file) {
            remaining.insert(file)
        }
        entryFiles[key] = remaining
    }

    /// Reads the header of every entry file, merges equivalent keys, and migrates legacy files.
    ///
    /// - Returns: The header of each key's newest entry.
    private func scan() -> [KeyType: EntryHeader] {
        hasLoaded = true
        entryFiles.removeAll()
        currentFiles.removeAll()
        unreadFiles.removeAll()
        outdatedKeys.removeAll()
        var newest: [KeyType: ScannedFile] = [:]
        var unreadable: Set<URL> = []
        let fileURLs = fileNames().sorted().map { directory.appendingPathComponent($0) }
        for fileURL in fileURLs where fileURL.pathExtension == entryFileExtension {
            do {
                let scanned = try format.readHeader(of: fileURL)
                guard let key = KeyType(stringValue: scanned.header.key) else {
                    _ = removeFile(at: fileURL)
                    continue
                }
                entryFiles[key, default: []].insert(fileURL)
                if let previous = newest[key]?.header,
                   previous.creation > scanned.header.creation ||
                   (previous.creation == scanned.header.creation && previous.lastAccess >= scanned.header.lastAccess) {
                    continue
                }
                newest[key] = scanned
            } catch {
                log(error)
                if isDamaged(error) {
                    _ = removeFile(at: fileURL)
                } else {
                    unreadable.insert(fileURL)
                }
            }
        }
        unreadFiles = Array(unreadable)
        var headers: [KeyType: EntryHeader] = [:]
        for (key, scanned) in newest {
            headers[key] = scanned.header
            currentFiles[key] = scanned.url
            let url = entryFileURL(for: key)
            // An entry file that can't be read may be newer, so don't migrate over it.
            guard entryFiles[key] != Set([url]) || scanned.isLegacyFormat, !unreadable.contains(url) else {
                continue
            }
            do {
                let file = try format.decodeFile(at: scanned.url)
                try write(format.encode(header: file.header, value: file.value, for: url), to: url)
                currentFiles[key] = url
                removeLegacyFiles(for: key, keeping: url)
            } catch {
                log(error)
            }
        }
        return headers
    }

}

extension URL {
    /// The root directory for disk storage, named after the bundle identifier or,
    /// for processes without one such as command-line tools, the process name.
    static var swiftStashCacheDirectory: URL {
        let owner = cacheDirectoryOwner(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            processName: ProcessInfo.processInfo.processName
        )
        #if os(Linux)
            let baseURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
        #else
            let baseURL = URL.cachesDirectory
        #endif
        let url = baseURL.appendingPathComponent("\(owner)-cache")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func cacheDirectoryOwner(bundleIdentifier: String?, processName: String) -> String {
        bundleIdentifier ?? processName
    }
}

/// Whether an error from ``EntryFileFormat`` means an entry file's contents are unusable.
///
/// Any other error means the file couldn't be read, perhaps only for now, as with a protected
/// file while the device is locked or when the process has too many files open.
private func isDamaged(_ error: any Error) -> Bool {
    error is DecodingError || error is CryptoKitError || (error as? CocoaError)?.code == .fileReadCorruptFile
}

#if canImport(os)
    private let logger = Logger(subsystem: "SwiftStash", category: "DiskStorageEngine")
#endif

/// Identifies an error without its details, which can contain cache keys or parts of values, such
/// as the coding path of a `DecodingError`.
func redactedDescription(of error: any Error) -> String {
    if let error = error as? CocoaError {
        return "CocoaError \(error.code.rawValue)"
    }
    return String(describing: type(of: error))
}

/// Reports an error the engine recovered from, to the unified log on Apple platforms and to
/// standard error elsewhere.
///
/// Only the unified log receives the error's details, marked private so they're hidden by default.
private func log(_ error: any Error) {
    #if canImport(os)
        logger.error("\(redactedDescription(of: error), privacy: .public): \(String(describing: error), privacy: .private)")
    #else
        FileHandle.standardError.write(Data("SwiftStash: \(redactedDescription(of: error))\n".utf8))
    #endif
}
