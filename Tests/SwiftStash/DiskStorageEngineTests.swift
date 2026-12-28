import Foundation
@testable import SwiftStash
import Testing

#if canImport(CryptoKit)
    import CryptoKit
#endif

struct DiskStorageEngineTests {

    private let directories = TestDirectories()

    private enum TestKey: String, CacheKey {
        case known
    }

    private func createEngineWithDirectory(_ name: String) -> DiskStorageEngine<String, String, TextDiskStorageSerializer> {
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return DiskStorageEngine(
            directory: name,
            serializer: TextDiskStorageSerializer()
        )
    }

    @Test func `persist and load entry`() {
        let dirName = directories.make("TestPersistLoad")
        let engine = createEngineWithDirectory(dirName)

        let entry = CacheEntry(key: "testKey", value: "testValue")
        let persistResult = engine.persist(entry)
        #expect(persistResult == true)

        let loadedEntries = engine.load()
        #expect(loadedEntries.count == 1)
        #expect(loadedEntries.first?.key == "testKey")
        #expect(loadedEntries.first?.value == "testValue")

        engine.clear()
    }

    @Test func `init creates missing directory`() {
        let dirName = directories.make("TestCreatesDirectory")
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(dirName)
        #expect(!FileManager.default.fileExists(atPath: directory.path))

        let engine = DiskStorageEngine(directory: dirName, serializer: TextDiskStorageSerializer())

        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
        #expect(engine.persist(CacheEntry(key: "testKey", value: "testValue")))
        #expect(engine.load().map(\.value) == ["testValue"])
    }

    @Test func `persist recreates a removed directory`() throws {
        let dirName = directories.make("TestRemovedDirectory")
        let engine = DiskStorageEngine(directory: dirName, serializer: TextDiskStorageSerializer())
        #expect(engine.persist(CacheEntry(key: "before", value: "value")))

        try FileManager.default.removeItem(at: URL.swiftStashCacheDirectory.appendingPathComponent(dirName))

        #expect(engine.persist(CacheEntry(key: "after", value: "value")))
        #expect(engine.load().map(\.key) == ["after"])
    }

    @Test func `cache keeps persisting after its directory is removed`() async throws {
        let dirName = directories.make("TestCacheRemovedDirectory")
        let cache = Cache(storageEngine: DiskStorageEngine(directory: dirName, serializer: TextDiskStorageSerializer()))
        await cache.add("value", for: "before")

        try FileManager.default.removeItem(at: URL.swiftStashCacheDirectory.appendingPathComponent(dirName))
        await cache.add("value", for: "after")
        #expect(await cache["after"] == "value")

        #expect(DiskStorageEngine(directory: dirName, serializer: TextDiskStorageSerializer()).load().map(\.key) == ["after"])
    }

    @Test func `entry file names are the lowercase hex SHA-256 of the key`() {
        #expect("key".cacheEntryFileName == "2c70e12b7a0646f92279f427c7b38e7334d8e5389cff167a1dc30e73f826b683.cache_entry")
        #expect(entryFileName(digest: [0x00, 0x0F, 0xA0, 0xFF]) == "000fa0ff.cache_entry")
    }

    @Test func `entries survive reloading through a symbolic link`() throws {
        let dirName = directories.make("TestSymbolicLink")
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftStashTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: target) }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: URL.swiftStashCacheDirectory.appendingPathComponent(dirName),
            withDestinationURL: target
        )
        #expect(DiskStorageEngine(directory: dirName, serializer: TextDiskStorageSerializer()).persist(CacheEntry(key: "key", value: "value")))

        #expect(DiskStorageEngine(directory: dirName, serializer: TextDiskStorageSerializer()).load().map(\.value) == ["value"])
        #expect(DiskStorageEngine(directory: dirName, serializer: TextDiskStorageSerializer()).load().map(\.value) == ["value"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path) == ["key".cacheEntryFileName])
    }

    @Test func `engine stores entries in a directory at any URL`() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SwiftStashTests-\(UUID().uuidString)")
            .appendingPathComponent("nested")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }

        let engine = DiskStorageEngine(directory: directory, keyType: String.self, serializer: TextDiskStorageSerializer())
        #expect(engine.persist(CacheEntry(key: "key", value: "value")))

        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(files == ["key".cacheEntryFileName])
        let reopened = DiskStorageEngine(directory: directory, keyType: String.self, serializer: TextDiskStorageSerializer())
        #expect(reopened.load().map(\.value) == ["value"])
    }

    @Test func `engine at a URL recreates its removed directory`() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftStashTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = DiskStorageEngine(directory: directory, keyType: String.self, serializer: TextDiskStorageSerializer())

        try FileManager.default.removeItem(at: directory)

        #expect(engine.persist(CacheEntry(key: "key", value: "value")))
        #expect(engine.load().map(\.value) == ["value"])
    }

    @Test func `long keys persist and load`() {
        let dirName = directories.make("TestLongKeys")
        let engine = createEngineWithDirectory(dirName)
        let key = String(repeating: "k", count: 1000)

        #expect(engine.persist(CacheEntry(key: key, value: "testValue")))

        let loadedEntries = engine.load()
        #expect(loadedEntries.map(\.key) == [key])
        #expect(loadedEntries.map(\.value) == ["testValue"])

        engine.clear()
    }

    @Test func `persist and load preserve access count`() {
        let dirName = directories.make("TestAccessCount")
        let engine = createEngineWithDirectory(dirName)
        let date = Date(timeIntervalSince1970: 1000)

        #expect(engine.persist(CacheEntry(key: "key", value: "value", creation: date, lastAccess: date, accessCount: 3)))

        #expect(createEngineWithDirectory(dirName).load().first?.accessCount == 3)
        engine.clear()
    }

    /// Stores `Data` values unchanged.
    private struct DataSerializer: DiskStorageSerializer {
        func serialize(_ value: Data) throws -> Data {
            value
        }

        func deserialize(_ data: Data) throws -> Data? {
            data
        }
    }

    private func entryFile(in name: String) throws -> Data {
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        return try Data(contentsOf: try #require(files.first))
    }

    @Test func `entry files store values unencoded`() throws {
        let name = directories.make("TestCompactFormat")
        let engine = DiskStorageEngine(directory: name, serializer: DataSerializer())
        let value = Data((0 ..< 30000).map { UInt8(truncatingIfNeeded: $0 &* 31) })

        #expect(engine.persist(CacheEntry(key: "key", value: value)))

        let file = try entryFile(in: name)
        #expect(file.starts(with: Data("SSE2".utf8)))
        #expect(file.suffix(value.count) == value)
        #expect(file.count < value.count + 512)
        #expect(engine.load().first?.value == value)
    }

    @Test func `entry files keep their name and byte layout`() throws {
        let name = directories.make("TestByteLayout")
        let engine = createEngineWithDirectory(name)
        let entry = CacheEntry(
            key: "key",
            value: "value",
            creation: Date(timeIntervalSince1970: 1000),
            lastAccess: Date(timeIntervalSince1970: 1001),
            accessCount: 2
        )

        #expect(engine.persist(entry))

        let header = Data(#"{"accessCount":2,"creation":1000,"key":"key","lastAccess":1001}"#.utf8)
        var expected = Data("SSE2".utf8)
        withUnsafeBytes(of: UInt32(header.count + 64).bigEndian) { expected.append(contentsOf: $0) }
        expected += header + Data(repeating: UInt8(ascii: " "), count: 64) + Data("value".utf8)
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == [
            "2c70e12b7a0646f92279f427c7b38e7334d8e5389cff167a1dc30e73f826b683.cache_entry"
        ])
        #expect(try entryFile(in: name) == expected)
    }

    @Test func `legacy JSON entries are rewritten in the current format`() throws {
        let name = directories.make("TestLegacyFormatMigration")
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        let engine = createEngineWithDirectory(name)
        try writeLegacyEntry(key: "key", value: "value", creation: 1000, lastAccess: 1001, directory: directory, fileName: "key".cacheEntryFileName)

        let entry = try #require(engine.load().first)

        #expect(entry.value == "value")
        #expect(entry.creation == Date(timeIntervalSince1970: 1000))
        #expect(try entryFile(in: name).starts(with: Data("SSE2".utf8)))
        #expect(createEngineWithDirectory(name).load().first?.value == "value")
    }

    @Test func `truncated entry files are removed`() throws {
        let name = directories.make("TestTruncatedEntry")
        let engine = createEngineWithDirectory(name)
        #expect(engine.persist(CacheEntry(key: "key", value: "value")))
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        let url = directory.appendingPathComponent("key".cacheEntryFileName)
        try Data(try Data(contentsOf: url).prefix(10)).write(to: url)

        #expect(createEngineWithDirectory(name).load().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func `delete removes entry`() {
        let dirName = directories.make("TestDelete")
        let engine = createEngineWithDirectory(dirName)

        let entry = CacheEntry(key: "testKey", value: "testValue")
        _ = engine.persist(entry)

        engine.delete(entry)

        let loadedEntries = engine.load()
        #expect(loadedEntries.isEmpty)

        engine.clear()
    }

    @Test func `clear removes all entries`() {
        let dirName = directories.make("TestClear")
        let engine = createEngineWithDirectory(dirName)

        let entry1 = CacheEntry(key: "key1", value: "value1")
        let entry2 = CacheEntry(key: "key2", value: "value2")
        _ = engine.persist(entry1)
        _ = engine.persist(entry2)

        engine.clear()

        // After clear, load should return empty
        let loadedEntries = engine.load()
        #expect(loadedEntries.isEmpty)
    }

    @Test func `clear keeps files it does not own`() throws {
        let dirName = directories.make("TestClearKeepsOtherFiles")
        let engine = createEngineWithDirectory(dirName)
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(dirName)
        let otherFile = directory.appendingPathComponent("notes.txt")
        try Data("keep me".utf8).write(to: otherFile)
        _ = engine.persist(CacheEntry(key: "key1", value: "value1"))

        engine.clear()

        #expect(engine.load().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["notes.txt"])
    }

    @Test func `clear removes files left by interrupted writes`() throws {
        let name = directories.make("TestClearInterruptedWrites")
        let engine = createEngineWithDirectory(name)
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        let leftovers = [
            temporaryFileName(for: "key".cacheEntryFileName),
            // The name Foundation gave its temporary files on macOS in earlier releases.
            "key".cacheEntryFileName + ".sb-7b7dfefb-LJUXYJ"
        ]
        let others = ["notes.cache_entry.txt", "notes.txt"]
        for fileName in leftovers + others {
            try Data("contents".utf8).write(to: directory.appendingPathComponent(fileName))
        }
        #expect(engine.load().isEmpty)

        engine.clear()

        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted() == others)
    }

    @Test func `a failed atomic write leaves no temporary file and keeps what it would replace`() throws {
        let name = directories.make("TestFailedAtomicWrite")
        let engine = createEngineWithDirectory(name)
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        // A file can't replace a directory.
        let occupied = directory.appendingPathComponent("key".cacheEntryFileName)
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: true)

        #expect(!engine.persist(CacheEntry(key: "key", value: "value")))

        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["key".cacheEntryFileName])
    }

    @Test func `cache directory owner prefers bundle identifier`() {
        #expect(URL.cacheDirectoryOwner(bundleIdentifier: "com.example.app", processName: "tool") == "com.example.app")
    }

    @Test func `cache directory owner falls back to process name`() {
        #expect(URL.cacheDirectoryOwner(bundleIdentifier: nil, processName: "tool") == "tool")
    }

    @Test func `load handles corrupted files`() throws {
        let dirName = directories.make("TestLoadCorrupted")
        let engine = createEngineWithDirectory(dirName)

        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(dirName)
        let corrupted = directory.appendingPathComponent("corrupted.cache_entry")
        try Data("not JSON".utf8).write(to: corrupted)

        // Add a valid entry alongside the corrupt file.
        let entry = CacheEntry(key: "validKey", value: "validValue")
        let persistResult = engine.persist(entry)
        #expect(persistResult == true)

        // Loading must retain the valid entry and remove the corrupt file.
        let loadedEntries = engine.load()
        #expect(loadedEntries.count == 1)
        #expect(!FileManager.default.fileExists(atPath: corrupted.path))
        #expect(loadedEntries.first?.key == "validKey")

        engine.clear()
    }

    @Test func `entry files that fail to read are kept`() throws {
        let name = directories.make("TestReadFailure")
        #expect(createEngineWithDirectory(name).persist(CacheEntry(key: "key", value: "value")))
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        let file = directory.appendingPathComponent("key".cacheEntryFileName)
        let aside = directory.appendingPathComponent("aside")
        let engine = createEngineWithDirectory(name)
        #expect(engine.loadMetadata()?.count == 1)
        // Reading a symbolic link to itself fails with an error that isn't about permissions.
        try FileManager.default.moveItem(at: file, to: aside)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: file)

        #expect(engine.loadValue(for: "key") == nil)
        #expect(createEngineWithDirectory(name).load().isEmpty)

        // Replacing the link fails if either engine deleted it.
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: aside, to: file)
        #expect(engine.loadValue(for: "key") == "value")
    }

    @Test func `entries with an infinite lifetime are persisted`() async {
        let name = directories.make("TestInfiniteLifetime")
        let cache = Cache(policy: .fifo(threshold: .infinity), storageEngine: createEngineWithDirectory(name))

        #expect(await cache.add("one", for: "a", expiresAfter: .infinity).expiration == nil)
        await cache.add([("b", "two")], expiresAfter: .infinity)

        #expect(createEngineWithDirectory(name).load().map(\.key).sorted() == ["a", "b"])
    }

    @Test func `logged errors do not reveal stored data`() {
        do {
            _ = try JSONDecoder().decode([String: Int].self, from: Data(#"{"account-1234":"secret"}"#.utf8))
            Issue.record("Decoding should fail")
        } catch {
            #expect(redactedDescription(of: error) == "DecodingError")
        }
        #expect(redactedDescription(of: CocoaError(.fileReadNoPermission)) == "CocoaError 257")
    }

    @Test func `load empty directory`() {
        let dirName = directories.make("TestLoadEmpty")
        let engine = createEngineWithDirectory(dirName)

        // Fresh directory should have no entries
        let loadedEntries = engine.load()
        #expect(loadedEntries.isEmpty)
    }

    @Test func `persist multiple entries and load`() {
        let dirName = directories.make("TestPersistMultiple")
        let engine = createEngineWithDirectory(dirName)

        let entry1 = CacheEntry(key: "key1", value: "value1")
        let entry2 = CacheEntry(key: "key2", value: "value2")
        let entry3 = CacheEntry(key: "key3", value: "value3")

        #expect(engine.persist(entry1) == true)
        #expect(engine.persist(entry2) == true)
        #expect(engine.persist(entry3) == true)

        let loadedEntries = engine.load()
        #expect(loadedEntries.count == 3)

        let keys = loadedEntries.map(\.key).sorted()
        #expect(keys == ["key1", "key2", "key3"])

        engine.clear()
    }

    @Test func `persist and load enum key`() {
        let dirName = directories.make("TestEnumKey")
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(dirName)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let engine = DiskStorageEngine(
            directory: dirName,
            keyType: TestKey.self,
            serializer: TextDiskStorageSerializer()
        )

        #expect(engine.persist(CacheEntry(key: .known, value: "value")))

        let entries = engine.load()
        #expect(entries.count == 1)
        #expect(entries.first?.key == .known)
        #expect(entries.first?.value == "value")

        engine.clear()
    }

    @Test func `typed key engines accept writing options`() {
        let dirName = directories.make("TestTypedKeyOptions")
        let engine = DiskStorageEngine(
            directory: dirName,
            keyType: TestKey.self,
            serializer: TextDiskStorageSerializer(),
            options: [.withoutOverwriting]
        )

        #expect(engine.persist(CacheEntry(key: .known, value: "old")))
        #expect(!engine.persist(CacheEntry(key: .known, value: "new")))
        #expect(engine.load().map(\.value) == ["old"])
    }

    @Test func `string and enum keys use the same disk representation`() {
        let dirName = directories.make("TestCompatibleKey")
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(dirName)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let stringEngine = DiskStorageEngine<String, String, TextDiskStorageSerializer>(
                directory: dirName,
                serializer: TextDiskStorageSerializer()
            )
            #expect(stringEngine.persist(CacheEntry(key: "known", value: "string")))
        }
        let enumEngine = DiskStorageEngine<TestKey, String, TextDiskStorageSerializer>(
            directory: dirName,
            keyType: TestKey.self,
            serializer: TextDiskStorageSerializer()
        )

        #expect(enumEngine.persist(CacheEntry(key: .known, value: "enum")))

        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        #expect(files.filter { $0.pathExtension == "cache_entry" }.count == 1)
        #expect(enumEngine.load().first?.value == "enum")

        enumEngine.clear()
    }

    @Test func `load removes entry with unknown enum key`() {
        let dirName = directories.make("TestUnknownEnumKey")
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(dirName)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let stringEngine = DiskStorageEngine<String, String, TextDiskStorageSerializer>(
                directory: dirName,
                serializer: TextDiskStorageSerializer()
            )
            #expect(stringEngine.persist(CacheEntry(key: "unknown", value: "value")))
        }
        let enumEngine = DiskStorageEngine<TestKey, String, TextDiskStorageSerializer>(
            directory: dirName,
            keyType: TestKey.self,
            serializer: TextDiskStorageSerializer()
        )

        #expect(enumEngine.load().isEmpty)

        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        #expect(files.allSatisfy { $0.pathExtension != "cache_entry" })

        enumEngine.clear()
    }

    private struct LegacyEntry: Encodable {
        let key: String
        let creation: Date
        let lastAccess: Date
        let value: Data
    }

    private func writeLegacyEntry(
        key: String,
        value: String,
        creation: Double,
        lastAccess: Double,
        directory: URL,
        fileName: String? = nil
    ) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let entry = LegacyEntry(
            key: key,
            creation: Date(timeIntervalSince1970: creation),
            lastAccess: Date(timeIntervalSince1970: lastAccess),
            value: Data(value.utf8)
        )
        // Reproduce the old filename format without Unicode normalization.
        #if canImport(CryptoKit)
            let filename = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        #else
            let filename = Data(key.utf8).base64EncodedString()
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "=", with: "")
        #endif
        try encoder.encode(entry).write(to: directory.appendingPathComponent(fileName ?? filename + ".cache_entry"))
    }

    @Test func `equivalent unicode keys share one file and stay deleted`() throws {
        let name = directories.make("TestUnicode")
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        let engine = createEngineWithDirectory(name)
        let composed = "\u{E9}"
        let decomposed = "e\u{301}"

        #expect(engine.persist(CacheEntry(key: composed, value: "old")))
        #expect(engine.persist(CacheEntry(key: decomposed, value: "new")))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 1)
        #expect(engine.load().first?.value == "new")

        engine.delete(CacheEntry(key: composed, value: "new"))
        #expect(createEngineWithDirectory(name).load().isEmpty)
    }

    @Test(arguments: [false, true]) func `legacy duplicates migrate the newest entry`(useLastAccess: Bool) throws {
        let name = directories.make("TestLegacyUnicode")
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        let engine = createEngineWithDirectory(name)
        try writeLegacyEntry(key: "\u{E9}", value: "old", creation: 1000, lastAccess: 1002, directory: directory)
        try writeLegacyEntry(key: "e\u{301}", value: "new", creation: useLastAccess ? 1000 : 1001, lastAccess: 1003, directory: directory)

        let entries = engine.load()
        #expect(entries.count == 1)
        #expect(entries.first?.value == "new")
        #expect(entries.first?.creation == Date(timeIntervalSince1970: useLastAccess ? 1000 : 1001))
        #expect(entries.first?.lastAccess == Date(timeIntervalSince1970: 1003))
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 1)
        #expect(createEngineWithDirectory(name).load().first?.value == "new")

        engine.delete(try #require(entries.first))
        #expect(createEngineWithDirectory(name).load().isEmpty)
    }

    @Test(arguments: [false, true]) func `legacy entries support mutation before loading`(overwrite: Bool) throws {
        let name = directories.make("TestLegacyMutation")
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try writeLegacyEntry(key: "e\u{301}", value: "old", creation: 1000, lastAccess: 1000, directory: directory)
        let engine = createEngineWithDirectory(name)
        let entry = CacheEntry(key: "\u{E9}", value: "new")
        if overwrite {
            #expect(engine.persist(entry))
            #expect(createEngineWithDirectory(name).load().first?.value == "new")
        }
        engine.delete(entry)
        #expect(createEngineWithDirectory(name).load().isEmpty)
    }

    @Test func `failed migration retains sources and delete removes all aliases`() throws {
        let name = directories.make("TestFailedMigration")
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Occupy the canonical filename so the migration write fails.
        try writeLegacyEntry(
            key: "\u{E9}", value: "old", creation: 1000, lastAccess: 1000, directory: directory,
            fileName: "\u{E9}".cacheEntryFileName
        )
        try writeLegacyEntry(key: "e\u{301}", value: "new", creation: 1001, lastAccess: 1001, directory: directory)
        let engine = DiskStorageEngine<String, String, TextDiskStorageSerializer>(
            directory: name, serializer: TextDiskStorageSerializer(), options: [.withoutOverwriting]
        )

        let entry = try #require(engine.load().first)
        #expect(entry.value == "new")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 2)
        engine.delete(entry)
        #expect(createEngineWithDirectory(name).load().isEmpty)
    }

    @Test func `legacy ISO 8601 timestamps remain readable`() throws {
        let name = directories.make("TestLegacyTimestamp")
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        let engine = createEngineWithDirectory(name)
        let json = #"{"key":"key","creation":"1970-01-01T00:16:40Z","lastAccess":"1970-01-01T00:16:41Z","value":"dmFsdWU="}"#
        try Data(json.utf8).write(to: directory.appendingPathComponent("legacy.cache_entry"))

        let entry = try #require(engine.load().first)
        #expect(entry.value == "value")
        #expect(entry.creation == Date(timeIntervalSince1970: 1000))
        #expect(entry.lastAccess == Date(timeIntervalSince1970: 1001))
        #expect(entry.accessCount == 0)
        #expect(entry.expiration == nil)
    }

    @Test func `fractional timestamps survive reload`() async throws {
        let name = directories.make("TestFractionalTimestamp")
        let engine = createEngineWithDirectory(name)
        let creation = Date(timeIntervalSince1970: 1000.875)
        let access = Date(timeIntervalSince1970: 1000.9375)
        #expect(engine.persist(CacheEntry(key: "key", value: "value", creation: creation, lastAccess: access)))
        let loaded = try #require(engine.load().first)
        #expect(loaded.creation == creation)
        #expect(loaded.lastAccess == access)

        let clock = ManualClock(now: Date(timeIntervalSince1970: 1000.9375))
        let cache = Cache(policy: .lru(threshold: 0.5), storageEngine: engine, clock: clock)
        await cache.evictExpired()
        #expect(await cache.count == 1)
    }

    @Test func `without overwriting preserves existing value`() throws {
        let name = directories.make("TestWritingOptions")
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let engine = DiskStorageEngine<String, String, TextDiskStorageSerializer>(
            directory: name, serializer: TextDiskStorageSerializer(), options: [.withoutOverwriting]
        )
        #expect(engine.persist(CacheEntry(key: "key", value: "old")))
        #expect(!engine.persist(CacheEntry(key: "key", value: "new")))
        #expect(engine.load().first?.value == "old")
    }

    @Test func `unsupported string encoding reports persistence failure`() throws {
        let name = directories.make("TestEncodingFailure")
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let engine = DiskStorageEngine(directory: name, serializer: TextDiskStorageSerializer(encoding: .ascii))
        #expect(!engine.persist(CacheEntry(key: "key", value: "🌍")))
        #expect(engine.load().isEmpty)
    }
}
