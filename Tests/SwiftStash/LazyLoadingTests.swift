import Foundation
@testable import SwiftStash
import Testing

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// A UTF-8 serializer that counts deserializations, to observe when values are read from disk.
private final class CountingSerializer: DiskStorageSerializer, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var serializations = 0

    var deserializeCount: Int {
        lock.withLock { count }
    }

    var serializeCount: Int {
        lock.withLock { serializations }
    }

    func serialize(_ value: String) throws -> Data {
        lock.withLock { serializations += 1 }
        return Data(value.utf8)
    }

    func deserialize(_ data: Data) throws -> String? {
        lock.withLock { count += 1 }
        return String(data: data, encoding: .utf8)
    }
}

struct LazyLoadingTests {
    private let clock = ManualClock(now: Date(timeIntervalSince1970: 1_746_364_519))
    private let directories = TestDirectories()
    private let encryptionKey = SymmetricKey(size: .bits256)

    private typealias LazyCache = Cache<DiskStorageEngine<String, String, CountingSerializer>>

    /// Stores entries in a new directory and returns its name.
    private func storeEntries(
        _ entries: [String: String],
        costLimit: CostLimit<String>? = nil,
        encryptionKey: SymmetricKey? = nil
    ) async -> String {
        let directory = directories.make("TestLazyLoading")
        let cache = Cache(
            policy: .fifo(threshold: 300),
            storageEngine: DiskStorageEngine(directory: directory, serializer: CountingSerializer(), encryptionKey: encryptionKey),
            clock: clock,
            costLimit: costLimit
        )
        await cache.add(entries.map { ($0.key, $0.value) })
        return directory
    }

    private func reopen(
        _ directory: String,
        serializer: CountingSerializer,
        policy: EvictionPolicy = .fifo(threshold: 300),
        costLimit: CostLimit<String>? = nil,
        encryptionKey: SymmetricKey? = nil
    ) -> LazyCache {
        Cache(
            policy: policy,
            storageEngine: DiskStorageEngine(directory: directory, serializer: serializer, encryptionKey: encryptionKey),
            clock: clock,
            costLimit: costLimit
        )
    }

    @Test func `creating a cache does not read values`() async {
        let directory = await storeEntries(["a": "one", "b": "two", "c": "three"])
        let serializer = CountingSerializer()

        let cache = reopen(directory, serializer: serializer)

        #expect(await cache.count == 3)
        #expect(await cache.contains("a"))
        #expect(serializer.deserializeCount == 0)
    }

    @Test func `values are read once on first use`() async {
        let directory = await storeEntries(["a": "one", "b": "two"])
        let serializer = CountingSerializer()
        let cache = reopen(directory, serializer: serializer)

        #expect(await cache["a"] == "one")
        #expect(await cache["a"] == "one")
        #expect(await cache.entry(for: "a")?.value == "one")
        #expect(serializer.deserializeCount == 1)

        #expect(Set(await cache.values()) == ["one", "two"])
        #expect(serializer.deserializeCount == 2)
    }

    @Test func `unload values releases values that can be reloaded`() async {
        let directory = await storeEntries(["a": "one"])
        let serializer = CountingSerializer()
        let cache = reopen(directory, serializer: serializer)
        #expect(await cache["a"] == "one")

        await cache.unloadValues()

        #expect(await cache.count == 1)
        #expect(await cache["a"] == "one")
        #expect(serializer.deserializeCount == 2)
    }

    @Test func `unload values keeps values that cannot be reloaded`() async {
        let cache = Cache(storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        await cache.add("value", for: "key")

        await cache.unloadValues()

        #expect(await cache["key"] == "value")
    }

    @Test func `removing and evicting unloaded entries deletes their files without reading them`() async {
        let directory = await storeEntries(["a": "one", "b": "two", "c": "three"])
        let serializer = CountingSerializer()
        let cache = reopen(directory, serializer: serializer)

        await cache.remove("a")
        await cache.evictUntil(maxCount: 1)

        #expect(serializer.deserializeCount == 0)
        #expect(await cache.keys() == ["c"])
        let reopened = reopen(directory, serializer: CountingSerializer())
        #expect(await reopened.keys() == ["c"])
    }

    @Test func `expired unloaded entries are removed without reading them`() async {
        let directory = await storeEntries(["a": "one"])
        let serializer = CountingSerializer()
        let cache = reopen(directory, serializer: serializer, policy: .fifo(threshold: 10))
        clock.advance(by: 10)

        #expect(await cache["a"] == nil)
        #expect(serializer.deserializeCount == 0)
        #expect(await reopen(directory, serializer: CountingSerializer()).isEmpty)
    }

    @Test func `unreadable values are removed when read`() async throws {
        let directory = await storeEntries(["a": "one", "b": "two"])
        let cache = reopen(directory, serializer: CountingSerializer())
        let file = URL.swiftStashCacheDirectory.appendingPathComponent(directory).appendingPathComponent("a".cacheEntryFileName)
        try FileManager.default.removeItem(at: file)

        #expect(await cache["a"] == nil)
        #expect(await cache.keys() == ["b"])
    }

    @Test func `stored costs are used without reading values`() async {
        let limit = CostLimit<String>(maxCost: 100) { $0.count }
        let directory = await storeEntries(["a": "one", "b": "three"], costLimit: limit)
        let serializer = CountingSerializer()

        let cache = reopen(directory, serializer: serializer, costLimit: limit)

        #expect(await cache.totalCost == 8)
        #expect(serializer.deserializeCount == 0)
    }

    @Test func `entries stored without a cost are read to compute it`() async {
        let directory = await storeEntries(["a": "one", "b": "three"])
        let serializer = CountingSerializer()

        let cache = reopen(directory, serializer: serializer, costLimit: CostLimit(maxCost: 100) { $0.count })

        #expect(await cache.totalCost == 8)
        #expect(serializer.deserializeCount == 2)
        #expect(await cache["a"] == "one")
        #expect(serializer.deserializeCount == 2)
    }

    @Test(arguments: [EvictionPolicy.fifo(threshold: 300), .lifo(threshold: 300), .lru(threshold: 300)], [false, true])
    func `computed costs are stored for later launches`(policy: EvictionPolicy, encrypted: Bool) async {
        let encryptionKey = encrypted ? encryptionKey : nil
        let directory = await storeEntries(["a": "one", "b": "three"], encryptionKey: encryptionKey)
        var deserializeCounts: [Int] = []

        for _ in 0 ..< 3 {
            let serializer = CountingSerializer()
            let cache = reopen(directory, serializer: serializer, policy: policy, costLimit: CostLimit(maxCost: 100) { $0.count }, encryptionKey: encryptionKey)
            #expect(await cache.totalCost == 8)
            deserializeCounts.append(serializer.deserializeCount)
        }

        #expect(deserializeCounts == [2, 0, 0])
        let cache = reopen(directory, serializer: CountingSerializer(), policy: policy, encryptionKey: encryptionKey)
        #expect(await Set(cache.values()) == ["one", "three"])
    }

    @Test func `costs that cannot be stored are computed again on the next launch`() async {
        let directory = await storeEntries(["a": "one", "b": "three"])

        for _ in 0 ..< 2 {
            let serializer = CountingSerializer()
            // The engine can't update entry files without overwriting them.
            let engine = DiskStorageEngine(directory: directory, keyType: String.self, serializer: serializer, options: [.withoutOverwriting])
            let cache = Cache(policy: .fifo(threshold: 300), storageEngine: engine, clock: clock, costLimit: CostLimit(maxCost: 100) { $0.count })
            #expect(await cache.totalCost == 8)
            #expect(await cache["a"] == "one")
            #expect(serializer.deserializeCount == 2)
        }
    }

    @Test func `disk engine loads metadata without values`() throws {
        let directory = directories.make("TestLoadMetadata")
        let serializer = CountingSerializer()
        let engine = DiskStorageEngine(directory: directory, serializer: serializer)
        let date = Date(timeIntervalSince1970: 1000)
        engine.persist(CacheEntry(key: "key", value: "value", creation: date, lastAccess: date, accessCount: 2, cost: 5))

        let reopened = DiskStorageEngine(directory: directory, serializer: serializer)
        let metadata = try #require(reopened.loadMetadata()?.first)

        #expect(metadata.key == "key")
        #expect(metadata.creation == date)
        #expect(metadata.accessCount == 2)
        #expect(metadata.cost == 5)
        #expect(serializer.deserializeCount == 0)
        #expect(reopened.loadValue(for: "key") == "value")
        #expect(reopened.loadValue(for: "missing") == nil)
    }

    @Test func `engines load eagerly by default`() {
        let engine = MemoryStorageEngine<String, String>()
        let date = Date(timeIntervalSince1970: 1000)

        #expect(engine.loadMetadata() == nil)
        #expect(engine.loadValue(for: "key") == nil)
        #expect(!engine.persistMetadata(CacheEntryMetadata(key: "key", creation: date, lastAccess: date)))
    }

    // MARK: - Metadata Updates

    private func fileURL(for key: String, in directory: String) -> URL {
        URL.swiftStashCacheDirectory.appendingPathComponent(directory).appendingPathComponent(key.cacheEntryFileName)
    }

    @Test func `lru reads update metadata without rewriting values`() async throws {
        let directory = await storeEntries(["a": "one"])
        let sizeBefore = try Data(contentsOf: fileURL(for: "a", in: directory)).count
        let serializer = CountingSerializer()
        let cache = reopen(directory, serializer: serializer, policy: .lru(threshold: 300))

        clock.advance(by: 5)
        #expect(await cache["a"] == "one")
        clock.advance(by: 5)
        #expect(await cache["a"] == "one")

        #expect(serializer.serializeCount == 0)
        #expect(try Data(contentsOf: fileURL(for: "a", in: directory)).count == sizeBefore)
        let metadata = try #require(DiskStorageEngine(directory: directory, serializer: CountingSerializer()).loadMetadata()?.first)
        #expect(metadata.accessCount == 2)
        #expect(metadata.lastAccess == clock.now)
    }

    @Test func `headers without room are rewritten around the value`() async throws {
        let directory = await storeEntries(["a": "one"])
        let url = fileURL(for: "a", in: directory)
        // Remove the header padding so the updated header can't be written in place.
        let file = try Data(contentsOf: url)
        let regionLength = file[4 ..< 8].reduce(0) { $0 << 8 | Int($1) }
        var header = Data(file[8 ..< 8 + regionLength])
        while header.last == UInt8(ascii: " ") {
            header.removeLast()
        }
        var compact = Data("SSE2".utf8)
        withUnsafeBytes(of: UInt32(header.count).bigEndian) { compact.append(contentsOf: $0) }
        try (compact + header + file[(8 + regionLength)...]).write(to: url)
        let serializer = CountingSerializer()
        let cache = reopen(directory, serializer: serializer, policy: .lru(threshold: 300))

        clock.advance(by: 5)
        #expect(await cache["a"] == "one")

        #expect(serializer.serializeCount == 0)
        let reopened = DiskStorageEngine(directory: directory, serializer: CountingSerializer())
        #expect(reopened.loadMetadata()?.first?.accessCount == 1)
        #expect(reopened.loadValue(for: "a") == "one")
    }

    @Test func `persist metadata fails without an entry file`() {
        let engine = DiskStorageEngine(directory: directories.make("TestMissingMetadata"), serializer: CountingSerializer())
        let date = Date(timeIntervalSince1970: 1000)

        #expect(!engine.persistMetadata(CacheEntryMetadata(key: "missing", creation: date, lastAccess: date)))
    }

    @Test func `persist metadata respects without overwriting`() {
        let engine = DiskStorageEngine<String, String, CountingSerializer>(
            directory: directories.make("TestMetadataWithoutOverwriting"),
            serializer: CountingSerializer(),
            options: [.withoutOverwriting]
        )
        let date = Date(timeIntervalSince1970: 1000)
        let entry = CacheEntry(key: "key", value: "value", creation: date, lastAccess: date)
        #expect(engine.persist(entry))

        var metadata = entry.metadata
        metadata.updateLastAccess(at: date.addingTimeInterval(1))

        #expect(!engine.persistMetadata(metadata))
        #expect(engine.loadMetadata()?.first?.lastAccess == date)
    }

    // MARK: - Encrypted Entry Files

    /// The only entry file in a directory.
    private func onlyEntryFile(in directory: String) throws -> URL {
        let urls = try FileManager.default.contentsOfDirectory(
            at: URL.swiftStashCacheDirectory.appendingPathComponent(directory),
            includingPropertiesForKeys: nil
        )
        #expect(urls.count == 1)
        return try #require(urls.first)
    }

    /// An encrypted entry file's sealed entry header and sealed value.
    private func sealedRegions(of url: URL) throws -> (header: Data, value: Data) {
        let file = try Data(contentsOf: url)
        let headerLength = file[4 ..< 8].reduce(0) { $0 << 8 | Int($1) }
        return (Data(file[8 ..< 8 + headerLength]), Data(file[(8 + headerLength)...]))
    }

    /// An engine encrypting entry files in a directory.
    private func encryptedEngine(_ directory: String, options: Data.WritingOptions = [.atomic]) -> DiskStorageEngine<String, String, CountingSerializer> {
        DiskStorageEngine(directory: directory, serializer: CountingSerializer(), options: options, encryptionKey: encryptionKey)
    }

    @Test func `creating an encrypted cache does not read values`() async {
        let directory = await storeEntries(["a": "one", "b": "two"], encryptionKey: encryptionKey)
        let serializer = CountingSerializer()

        let cache = reopen(directory, serializer: serializer, encryptionKey: encryptionKey)

        #expect(await cache.count == 2)
        #expect(serializer.deserializeCount == 0)
        #expect(await cache["a"] == "one")
        #expect(serializer.deserializeCount == 1)
    }

    @Test func `encrypted LRU reads re-seal only the entry header`() async throws {
        let directory = await storeEntries(["a": "one"], encryptionKey: encryptionKey)
        let url = try onlyEntryFile(in: directory)
        let before = try sealedRegions(of: url)
        let sizeBefore = try Data(contentsOf: url).count
        let serializer = CountingSerializer()
        let cache = reopen(directory, serializer: serializer, policy: .lru(threshold: 300), encryptionKey: encryptionKey)

        clock.advance(by: 5)
        #expect(await cache["a"] == "one")
        clock.advance(by: 5)
        #expect(await cache["a"] == "one")

        #expect(serializer.serializeCount == 0)
        #expect(try Data(contentsOf: url).count == sizeBefore)
        let after = try sealedRegions(of: url)
        #expect(after.value == before.value)
        #expect(after.header != before.header)
        let metadata = try #require(encryptedEngine(directory).loadMetadata()?.first)
        #expect(metadata.accessCount == 2)
        #expect(metadata.lastAccess == clock.now)
    }

    @Test func `encrypted headers without room are rewritten around the sealed value`() async throws {
        let directory = directories.make("TestEncryptedHeaderWithoutRoom")
        #expect(encryptedEngine(directory).persist(CacheEntry(key: "a", value: "one", creation: clock.now, lastAccess: clock.now, accessCount: 9)))
        let url = try onlyEntryFile(in: directory)
        // Re-seal the entry header without padding, so the next access count (10) doesn't fit.
        let cipher = EntryFileCipher(encryptionKey: encryptionKey)
        let regions = try sealedRegions(of: url)
        var header = try cipher.open(regions.header, as: .header, inFileNamed: url.lastPathComponent)
        while header.last == UInt8(ascii: " ") {
            header.removeLast()
        }
        let compactHeader = try cipher.seal(header, as: .header, inFileNamed: url.lastPathComponent)
        var compact = Data("SSC1".utf8)
        withUnsafeBytes(of: UInt32(compactHeader.count).bigEndian) { compact.append(contentsOf: $0) }
        try (compact + compactHeader + regions.value).write(to: url)
        let serializer = CountingSerializer()
        let cache = reopen(directory, serializer: serializer, policy: .lru(threshold: 300), encryptionKey: encryptionKey)

        clock.advance(by: 5)
        #expect(await cache["a"] == "one")

        #expect(serializer.serializeCount == 0)
        #expect(try sealedRegions(of: url).value == regions.value)
        let reopened = encryptedEngine(directory)
        let metadata = try #require(reopened.loadMetadata()?.first)
        #expect(metadata.accessCount == 10)
        #expect(metadata.lastAccess == clock.now)
        #expect(reopened.loadValue(for: "a") == "one")
    }

    @Test func `re-sealing an entry header uses a fresh nonce`() throws {
        let directory = directories.make("TestEncryptedFreshNonce")
        let engine = encryptedEngine(directory)
        let entry = CacheEntry(key: "a", value: "one", creation: clock.now, lastAccess: clock.now)
        #expect(engine.persist(entry))
        let url = try onlyEntryFile(in: directory)
        let before = try sealedRegions(of: url)

        #expect(engine.persistMetadata(entry.metadata))

        let after = try sealedRegions(of: url)
        #expect(after.header.count == before.header.count)
        #expect(after.header.prefix(12) != before.header.prefix(12))
        #expect(after.value == before.value)
    }

    @Test func `encrypted values that cannot be decrypted are removed when read`() async throws {
        let directory = await storeEntries(["a": "one"], encryptionKey: encryptionKey)
        let url = try onlyEntryFile(in: directory)
        #expect(encryptedEngine(directory).persist(CacheEntry(key: "b", value: "two", creation: clock.now, lastAccess: clock.now)))
        let cache = reopen(directory, serializer: CountingSerializer(), encryptionKey: encryptionKey)
        #expect(await cache.count == 2)
        var data = try Data(contentsOf: url)
        data[data.count - 1] ^= 0x01
        try data.write(to: url)

        #expect(await cache["a"] == nil)
        #expect(await cache.keys() == ["b"])
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func `encrypted persist metadata fails without an entry file`() {
        let date = Date(timeIntervalSince1970: 1000)

        #expect(!encryptedEngine(directories.make("TestEncryptedMissingMetadata")).persistMetadata(
            CacheEntryMetadata(key: "missing", creation: date, lastAccess: date)
        ))
    }

    @Test func `encrypted persist metadata respects without overwriting`() {
        let engine = encryptedEngine(directories.make("TestEncryptedMetadataWithoutOverwriting"), options: [.withoutOverwriting])
        let date = Date(timeIntervalSince1970: 1000)
        let entry = CacheEntry(key: "key", value: "value", creation: date, lastAccess: date)
        #expect(engine.persist(entry))

        var metadata = entry.metadata
        metadata.updateLastAccess(at: date.addingTimeInterval(1))

        #expect(!engine.persistMetadata(metadata))
        #expect(engine.loadMetadata()?.first?.lastAccess == date)
    }
}
