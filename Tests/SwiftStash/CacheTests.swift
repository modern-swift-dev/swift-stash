import Foundation
@testable import SwiftStash
import Testing

struct CacheTests {

    // MARK: - Test Data Structures

    private struct TestItem: Sendable, Identifiable, Equatable, ExpressibleByStringLiteral {
        let id: String
        let value: String

        init(id: String, value: String) {
            self.id = id
            self.value = value
        }

        init(stringLiteral value: StringLiteralType) {
            self.id = UUID().uuidString
            self.value = value
        }
    }

    private enum TestKey: String, CacheKey, CaseIterable {
        case first
        case second
        case third
    }

    private struct KeyedTestItem: Sendable, Identifiable, Equatable {
        let id: TestKey
        let value: String
    }

    private let clock = ManualClock(now: Date(timeIntervalSince1970: 1_746_364_519))

    @Test func `fifo eviction by threshold`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .fifo(threshold: 15.0), storageEngine: storage, clock: clock)

        // Add items individually
        await cache.add(TestItem(id: "1", value: "first"))
        clock.advance(by: 1)
        await cache.add(TestItem(id: "2", value: "second"))
        clock.advance(by: 1)
        await cache.add(TestItem(id: "3", value: "third"))
        clock.advance(by: 15)

        // Evict expired
        await cache.evictExpired()

        // Should have evicted all items
        let isEmpty = await cache.isEmpty
        #expect(isEmpty)
    }

    @Test func `fifo eviction by count`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .fifo(threshold: 15.0), storageEngine: storage, clock: clock)

        // Add items individually
        await cache.add(TestItem(id: "1", value: "first"))
        clock.advance(by: 1)
        await cache.add(TestItem(id: "2", value: "second"))
        clock.advance(by: 1)
        await cache.add(TestItem(id: "3", value: "third"))
        clock.advance(by: 1)

        // Evict until only 1 remains
        await cache.evictUntil(maxCount: 1)

        // Should have 1 item - the last one added (since FIFO removes oldest first)
        let count = await cache.count
        let lastItem = await cache["3"]
        #expect(count == 1)
        #expect(lastItem != nil)
    }

    // MARK: - LIFO Tests

    @Test func `lifo eviction by count`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lifo(threshold: 15.0), storageEngine: storage, clock: clock)

        // Add items individually
        await cache.add(TestItem(id: "1", value: "first"))
        clock.advance(by: 1)
        await cache.add(TestItem(id: "2", value: "second"))
        clock.advance(by: 1)
        await cache.add(TestItem(id: "3", value: "third"))
        clock.advance(by: 1)

        // Evict until only 1 remains
        await cache.evictUntil(maxCount: 1)

        // Should have 1 item - the first one added (since LIFO removes newest first)
        let count = await cache.count
        let firstItem = await cache["1"]
        #expect(count == 1)
        #expect(firstItem != nil)
    }

    // MARK: - LRU Tests

    @Test func `lru eviction by threshold`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 15.0), storageEngine: storage, clock: clock)

        // Add items individually
        await cache.add(TestItem(id: "1", value: "first"))
        clock.advance(by: 1)
        await cache.add(TestItem(id: "2", value: "second"))
        clock.advance(by: 1)
        await cache.add(TestItem(id: "3", value: "third"))
        clock.advance(by: 12)

        // Access item "2" before it expires to make it most recently used
        _ = await cache["2"]
        clock.advance(by: 4)

        await cache.evictExpired()

        // Should have evicted all except most recently used
        let count = await cache.count
        let item = await cache["2"]
        #expect(count == 1)
        #expect(item != nil)
    }

    @Test func `lru eviction by count`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 15.0), storageEngine: storage, clock: clock)

        // Add items individually
        await cache.add(TestItem(id: "1", value: "first"))
        clock.advance(by: 1)
        await cache.add(TestItem(id: "2", value: "second"))
        clock.advance(by: 1)
        await cache.add(TestItem(id: "3", value: "third"))
        clock.advance(by: 5)

        // Access items in specific order
        _ = await cache["1"]
        clock.advance(by: 1)
        _ = await cache["3"]
        clock.advance(by: 1)

        // Evict until only 1 remains
        await cache.evictUntil(maxCount: 1)

        // Should keep most recently accessed item
        let count = await cache.count
        let item = await cache["3"]
        #expect(count == 1)
        #expect(item != nil)
    }

    // MARK: - Cache Utility Methods Tests

    @Test func `keys returns all keys`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: storage, clock: clock)

        await cache.add(TestItem(id: "a", value: "first"), for: "a")
        await cache.add(TestItem(id: "b", value: "second"), for: "b")
        await cache.add(TestItem(id: "c", value: "third"), for: "c")

        let keys = await cache.keys()
        #expect(keys.sorted() == ["a", "b", "c"])
    }

    @Test func `values returns all values`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: storage, clock: clock)

        await cache.add(TestItem(id: "1", value: "first"), for: "1")
        await cache.add(TestItem(id: "2", value: "second"), for: "2")

        let values = await cache.values()
        #expect(values.count == 2)
        #expect(values.contains { $0.value == "first" })
        #expect(values.contains { $0.value == "second" })
    }

    @Test func `entry returns entry and updates access`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: storage, clock: clock)

        await cache.add(TestItem(id: "key1", value: "value1"), for: "key1")

        let entry = await cache.entry(for: "key1")
        #expect(entry != nil)
        #expect(entry?.key == "key1")
        #expect(entry?.value.value == "value1")
    }

    private enum ReadMethod: CaseIterable {
        case subscriptValue
        case entry
    }

    @Test func `reads persist access across reload`() async throws {
        for method in ReadMethod.allCases {
            let directory = directories.make("TestReadPersistence")
            let directoryURL = URL.swiftStashCacheDirectory.appendingPathComponent(directory)
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let storage = DiskStorageEngine<String, String, TextDiskStorageSerializer>(
                directory: directory,
                serializer: TextDiskStorageSerializer()
            )
            let cache = Cache(policy: .lru(threshold: 10), storageEngine: storage, clock: clock)
            await cache.add([("first", "one"), ("second", "two")])
            clock.advance(by: 9)

            switch method {
                case .subscriptValue:
                    #expect(await cache["first"] == "one")
                case .entry:
                    #expect(await cache.entry(for: "first")?.value == "one")
            }

            clock.advance(by: 2)
            let reloaded = Cache(
                policy: .lru(threshold: 10),
                storageEngine: DiskStorageEngine<String, String, TextDiskStorageSerializer>(
                    directory: directory,
                    serializer: TextDiskStorageSerializer()
                ),
                clock: clock
            )
            await reloaded.evictExpired()
            #expect(await reloaded.keys() == ["first"])

            // The access extends the lifetime only until its own threshold boundary.
            clock.advance(by: 8)
            await reloaded.evictExpired()
            #expect(await reloaded.isEmpty)
        }
    }

    @Test func `expiration includes threshold boundary for every policy`() async {
        typealias TestCache = Cache<MemoryStorageEngine<String, String>>
        let caches = [
            TestCache(policy: .fifo(threshold: 10), storageEngine: MemoryStorageEngine(), clock: clock),
            TestCache(policy: .lifo(threshold: 10), storageEngine: MemoryStorageEngine(), clock: clock),
            TestCache(policy: .lru(threshold: 10), storageEngine: MemoryStorageEngine(), clock: clock)
        ]
        for cache in caches {
            await cache.add("old", for: "expired")
            clock.advance(by: 1)
            await cache.add("new", for: "retained")
            clock.advance(by: 9)

            await cache.evictExpired()

            #expect(await cache.keys() == ["retained"])
        }
    }

    private let directories = TestDirectories()

    /// The eviction policies, each with a 10-second threshold.
    static let policies: [EvictionPolicy] = [.fifo(threshold: 10), .lifo(threshold: 10), .lru(threshold: 10)]

    @Test func `cache type is derived from the storage engine`() async {
        typealias IntCache = Cache<MemoryStorageEngine<String, Int>>
        let valueType: IntCache.CacheType.Type = Int.self
        let keyType: IntCache.KeyType.Type = String.self
        #expect(valueType == Int.self)
        #expect(keyType == String.self)

        let cache: IntCache = Cache(storageEngine: MemoryStorageEngine())
        await cache.add(42, for: "answer")
        #expect(await cache["answer"] == 42)
    }

    @Test func `nested eviction policy name refers to the shared type`() {
        let nested: Cache<MemoryStorageEngine<String, String>>.EvictionPolicy = .lru(threshold: 10)
        let shared: EvictionPolicy = nested
        #expect(shared == .lru(threshold: 10))
        #expect(shared != .fifo(threshold: 10))
    }

    @Test(arguments: Self.policies) func `subscript does not return expired values`(
        policy: EvictionPolicy
    ) async {
        let cache = Cache(policy: policy, storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        await cache.add("value", for: "key")
        clock.advance(by: 10)

        #expect(await cache["key"] == nil)
        #expect(await cache.isEmpty)
    }

    @Test(arguments: Self.policies) func `entry does not return expired entries`(
        policy: EvictionPolicy
    ) async {
        let cache = Cache(policy: policy, storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        await cache.add("value", for: "key")
        clock.advance(by: 10)

        #expect(await cache.entry(for: "key") == nil)
        #expect(await cache.isEmpty)
    }

    @Test(arguments: Self.policies) func `values skips expired values`(
        policy: EvictionPolicy
    ) async {
        let cache = Cache(policy: policy, storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        await cache.add("old", for: "expired")
        clock.advance(by: 5)
        await cache.add("new", for: "fresh")
        clock.advance(by: 5)

        #expect(await cache.values() == ["new"])
        #expect(await cache.keys() == ["fresh"])
    }

    @Test(arguments: Self.policies) func `values read just before expiry are returned`(
        policy: EvictionPolicy
    ) async {
        let cache = Cache(policy: policy, storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        await cache.add("value", for: "key")
        clock.advance(by: 9.999)

        #expect(await cache["key"] == "value")
    }

    @Test func `expired read removes the entry from storage`() async {
        let directory = directories.make("TestExpiredRead")
        let storage = DiskStorageEngine(directory: directory, serializer: TextDiskStorageSerializer())
        let cache = Cache(policy: .fifo(threshold: 10), storageEngine: storage, clock: clock)
        await cache.add("value", for: "key")
        clock.advance(by: 10)

        #expect(await cache["key"] == nil)

        let reloaded = DiskStorageEngine(directory: directory, serializer: TextDiskStorageSerializer())
        #expect(reloaded.load().isEmpty)
    }

    @Test(arguments: Self.policies) func `eviction breaks date ties by key`(policy: EvictionPolicy) async {
        let cache = Cache(policy: policy, storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        await cache.add(["c", "a", "e", "b", "d"].map { ($0, $0) })

        await cache.evictUntil(maxCount: 2)

        let expected: [String] = switch policy {
            case .fifo,
                 .lru: ["d", "e"]
            case .lifo: ["a", "b"]
        }
        #expect(await cache.keys().sorted() == expected)
    }

    /// A storage engine that counts persisted entries.
    /// Counts how often keys' string values are read, which happens once per entry the cache ranks.
    private final class RankingCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var reads = 0

        var total: Int {
            lock.withLock { reads }
        }

        func increment() {
            lock.withLock { reads += 1 }
        }
    }

    private struct CountedKey: CacheKey {
        let id: Int
        let counter: RankingCounter

        init(id: Int, counter: RankingCounter) {
            self.id = id
            self.counter = counter
        }

        init?(stringValue _: String) {
            nil
        }

        var stringValue: String {
            counter.increment()
            return String(id)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(id)
        }
    }

    @Test func `evicting one entry ranks each entry once`() async {
        let counter = RankingCounter()
        let cache = Cache(storageEngine: MemoryStorageEngine<CountedKey, Int>(), clock: clock, maxCount: 100)
        await cache.add((0 ..< 100).map { (CountedKey(id: $0, counter: counter), $0) })
        #expect(counter.total == 0)

        await cache.add(100, for: CountedKey(id: 100, counter: counter))

        #expect(await cache.count == 100)
        #expect(counter.total == 101)
    }

    @Test(arguments: [EvictionPolicy.fifo(threshold: 300), .lifo(threshold: 300), .lru(threshold: 300)], [2, 5, 99])
    func `evicting several entries ranks each entry at most twice and keeps the order`(policy: EvictionPolicy, evicted: Int) async {
        let counter = RankingCounter()
        let cache = Cache(policy: policy, storageEngine: MemoryStorageEngine<CountedKey, Int>(), clock: clock)
        // Pairs of entries have equal dates, which their keys' strings order.
        for id in stride(from: 100, to: 200, by: 2) {
            await cache.add([id + 1, id].map { (CountedKey(id: $0, counter: counter), $0) })
            clock.advance(by: 1)
        }

        await cache.evictUntil(maxCount: 100 - evicted)

        #expect(counter.total <= 200)
        let kept = await cache.values().sorted()
        #expect(kept == (policy == .lifo(threshold: 300) ? Array(100 ..< 200 - evicted) : Array(100 + evicted ..< 200)))
    }

    private final class CountingStorageEngine: StorageEngine, @unchecked Sendable {
        private(set) var persistCount = 0

        func load() -> [CacheEntry<String, String>] {
            []
        }

        func delete(_: CacheEntry<String, String>) {}
        func delete(forKey _: String) {}
        func persist(_: CacheEntry<String, String>) -> Bool {
            persistCount += 1
            return true
        }

        func clear() {}
    }

    @Test(arguments: Self.policies) func `reads persist access only for LRU`(policy: EvictionPolicy) async {
        let storage = CountingStorageEngine()
        let cache = Cache(policy: policy, storageEngine: storage, clock: clock)
        await cache.add("one", for: "first")
        await cache.add("two", for: "second")
        #expect(storage.persistCount == 2)

        clock.advance(by: 1)
        _ = await cache["first"]
        clock.advance(by: 1)
        _ = await cache.entry(for: "first")
        _ = await cache.values()

        #expect(storage.persistCount == (policy == .lru(threshold: 10) ? 4 : 2))
    }

    @Test(arguments: Self.policies) func `contains reports unexpired entries`(policy: EvictionPolicy) async {
        let cache = Cache(policy: policy, storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        await cache.add("value", for: "key")

        #expect(await cache.contains("key"))
        #expect(await !cache.contains("missing"))

        clock.advance(by: 10)
        #expect(await !cache.contains("key"))
    }

    @Test func `contains does not record access`() async {
        let storage = CountingStorageEngine()
        let cache = Cache(policy: .lru(threshold: 10), storageEngine: storage, clock: clock)
        await cache.add("one", for: "first")
        clock.advance(by: 1)
        await cache.add("two", for: "second")
        clock.advance(by: 1)

        #expect(await cache.contains("first"))
        await cache.evictUntil(maxCount: 1)

        #expect(storage.persistCount == 2)
        #expect(await cache.keys() == ["second"])
    }

    @Test(arguments: [EvictionPolicy.fifo(threshold: .infinity), .lifo(threshold: .infinity), .lru(threshold: .infinity)])
    func `infinite thresholds never expire entries`(policy: EvictionPolicy) async {
        let cache = Cache(policy: policy, storageEngine: MemoryStorageEngine<String, String>(), clock: clock, maxCount: 2)
        await cache.add("one", for: "first")
        await cache.add("lifetime", for: "limited", expiresAfter: 60)

        clock.advance(by: 1_000_000_000)
        await cache.evictExpired()

        #expect(await cache.keys() == ["first"])
        #expect(await cache["first"] == "one")
    }

    @Test func `entries evicted as they are added are not persisted`() async {
        let storage = CountingStorageEngine()
        let cache = Cache(policy: .lifo(threshold: 300), storageEngine: storage, clock: clock, maxCount: 1)

        await cache.add("one", for: "first")
        clock.advance(by: 1)
        await cache.add("two", for: "second")
        await cache.add([("three", "third"), ("four", "fourth")])

        #expect(await cache.keys() == ["first"])
        #expect(storage.persistCount == 1)
    }

    @Test func `entries over the cost limit are not persisted`() async {
        let storage = CountingStorageEngine()
        let cache = Cache(
            storageEngine: storage,
            clock: clock,
            costLimit: CostLimit(maxCost: 3) { $0.count }
        )

        await cache.add("one", for: "small")
        await cache.add("too long", for: "large")

        #expect(await cache.keys() == ["small"])
        #expect(storage.persistCount == 1)
    }

    @Test func `lru persists an entry's access once per interval`() async {
        let storage = CountingStorageEngine()
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: storage, clock: clock)
        await cache.add("value", for: "key")
        #expect(storage.persistCount == 1)

        for _ in 0 ..< 10 {
            clock.advance(by: 1)
            _ = await cache["key"]
        }
        // Reads 3, 6, and 9 seconds after the last persisted access are persisted.
        #expect(storage.persistCount == 4)
        #expect(await cache.entry(for: "key")?.accessCount == 11)
    }

    @Test func `access persistence interval is a hundredth of the threshold up to a minute`() {
        typealias TestCache = Cache<MemoryStorageEngine<String, String>>
        #expect(TestCache.accessPersistenceInterval(for: 10) == 0.1)
        #expect(TestCache.accessPersistenceInterval(for: 300) == 3)
        #expect(TestCache.accessPersistenceInterval(for: 86400) == 60)
        #expect(TestCache.accessPersistenceInterval(for: .infinity) == 60)
        #expect(TestCache.accessPersistenceInterval(for: 0) == 0)
    }

    @Test func `lru access count survives reload`() async {
        let directory = directories.make("TestAccessCountReload")
        let cache = Cache(
            policy: .lru(threshold: 300),
            storageEngine: DiskStorageEngine(directory: directory, serializer: TextDiskStorageSerializer()),
            clock: clock
        )
        await cache.add("value", for: "key")
        clock.advance(by: 3)
        _ = await cache["key"]
        clock.advance(by: 3)
        _ = await cache["key"]

        let reloaded = Cache(
            policy: .lru(threshold: 300),
            storageEngine: DiskStorageEngine(directory: directory, serializer: TextDiskStorageSerializer()),
            clock: clock
        )
        #expect(await reloaded.entry(for: "key")?.accessCount == 3)
    }

    @Test func `init is synchronous and loads stored entries`() async {
        let directory = directories.make("TestSynchronousInit")
        let storage = DiskStorageEngine(directory: directory, serializer: TextDiskStorageSerializer())
        storage.persist(CacheEntry(key: "key", value: "value", creation: clock.now, lastAccess: clock.now))

        let cache = makeCacheSynchronously(directory: directory)

        #expect(await cache["key"] == "value")
    }

    private func makeCacheSynchronously(directory: String) -> Cache<DiskStorageEngine<String, String, TextDiskStorageSerializer>> {
        Cache(
            storageEngine: DiskStorageEngine(directory: directory, serializer: TextDiskStorageSerializer()),
            clock: clock
        )
    }

    @Test(arguments: Self.policies) func `add enforces max count`(policy: EvictionPolicy) async {
        let cache = Cache(policy: policy, storageEngine: MemoryStorageEngine<String, String>(), clock: clock, maxCount: 2)
        for key in ["a", "b", "c"] {
            await cache.add(key, for: key)
            clock.advance(by: 1)
        }

        let expected: [String] = switch policy {
            case .fifo,
                 .lru: ["b", "c"]
            case .lifo: ["a", "b"]
        }
        #expect(await cache.keys().sorted() == expected)
    }

    @Test func `batch add enforces max count`() async {
        let cache = Cache(policy: .fifo(threshold: 10), storageEngine: MemoryStorageEngine<String, String>(), clock: clock, maxCount: 3)
        await cache.add("old", for: "old")
        clock.advance(by: 1)

        await cache.add(["c", "a", "e", "b", "d"].map { ($0, $0) })

        #expect(await cache.keys().sorted() == ["c", "d", "e"])
    }

    @Test func `max count removes expired entries first`() async {
        // By count alone, LIFO would evict the new entry; the expired one goes first instead.
        let cache = Cache(policy: .lifo(threshold: 10), storageEngine: MemoryStorageEngine<String, String>(), clock: clock, maxCount: 2)
        await cache.add("old", for: "old")
        clock.advance(by: 5)
        await cache.add("recent", for: "recent")
        clock.advance(by: 5)

        await cache.add("new", for: "new")

        #expect(await cache.keys().sorted() == ["new", "recent"])
    }

    @Test func `without max count add keeps every entry`() async {
        let cache = Cache(policy: .fifo(threshold: 10), storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        await cache.add((0 ..< 100).map { ("\($0)", "\($0)") })

        #expect(await cache.count == 100)
    }

    @Test func `values does not change LRU order`() async {
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        // "b" is older, but sorts after "a", so a tie in access dates would evict "a".
        await cache.add("older", for: "b")
        clock.advance(by: 1)
        await cache.add("newer", for: "a")
        clock.advance(by: 1)

        #expect(Set(await cache.values()) == ["older", "newer"])
        clock.advance(by: 1)
        await cache.evictUntil(maxCount: 1)

        #expect(await cache.keys() == ["a"])
    }

    @Test func `values does not extend LRU lifetimes`() async {
        let cache = Cache(policy: .lru(threshold: 10), storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        await cache.add("value", for: "key")
        clock.advance(by: 9)
        #expect(await cache.values() == ["value"])

        clock.advance(by: 1)

        #expect(await cache.values().isEmpty)
        #expect(await cache.isEmpty)
    }

    // MARK: - Per-Entry Expiration

    @Test(arguments: [EvictionPolicy.fifo(threshold: 300), .lifo(threshold: 300), .lru(threshold: 300)])
    func `entry expires after its own lifetime`(policy: EvictionPolicy) async {
        let cache = Cache(policy: policy, storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        let entry = await cache.add("value", for: "key", expiresAfter: 10)
        #expect(entry.expiration == clock.now.addingTimeInterval(10))

        clock.advance(by: 9)
        #expect(await cache["key"] == "value")
        #expect(await cache.contains("key"))

        clock.advance(by: 1)
        #expect(await !cache.contains("key"))
        #expect(await cache["key"] == nil)
        #expect(await cache.isEmpty)
    }

    @Test func `policy threshold still applies to entries with longer lifetimes`() async {
        let cache = Cache(policy: .fifo(threshold: 10), storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        await cache.add("value", for: "key", expiresAfter: 300)
        clock.advance(by: 10)

        #expect(await cache["key"] == nil)
    }

    @Test func `reads do not extend an entry's lifetime`() async {
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        await cache.add("value", for: "key", expiresAfter: 10)
        for _ in 0 ..< 3 {
            clock.advance(by: 3)
            #expect(await cache["key"] == "value")
        }

        clock.advance(by: 1)

        #expect(await cache["key"] == nil)
    }

    @Test func `entries without lifetime follow only the policy`() async {
        let cache = Cache(policy: .fifo(threshold: 300), storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        let entry = await cache.add("value", for: "key")
        clock.advance(by: 299)

        #expect(entry.expiration == nil)
        #expect(await cache["key"] == "value")
    }

    @Test func `batch and identifiable adds accept a lifetime`() async {
        let cache = Cache(policy: .fifo(threshold: 300), storageEngine: MemoryStorageEngine<String, TestItem>(), clock: clock)
        await cache.add([("a", TestItem(id: "a", value: "a")), ("b", TestItem(id: "b", value: "b"))], expiresAfter: 10)
        await cache.add(TestItem(id: "c", value: "c"), expiresAfter: 20)
        await cache.add(TestItem(id: "d", value: "d"))
        clock.advance(by: 10)

        await cache.evictExpired()

        #expect(await cache.keys().sorted() == ["c", "d"])
        clock.advance(by: 10)
        await cache.evictExpired()
        #expect(await cache.keys() == ["d"])
    }

    @Test func `entry expiration survives reload`() async {
        let directory = directories.make("TestExpirationReload")
        let cache = Cache(
            policy: .fifo(threshold: 300),
            storageEngine: DiskStorageEngine(directory: directory, serializer: TextDiskStorageSerializer()),
            clock: clock
        )
        await cache.add("value", for: "key", expiresAfter: 10)

        let reloaded = Cache(
            policy: .fifo(threshold: 300),
            storageEngine: DiskStorageEngine(directory: directory, serializer: TextDiskStorageSerializer()),
            clock: clock
        )
        #expect(await reloaded["key"] == "value")
        clock.advance(by: 10)
        #expect(await reloaded["key"] == nil)
    }

    @Test func `entry returns nil for missing key`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: storage, clock: clock)

        let entry = await cache.entry(for: "nonexistent")
        #expect(entry == nil)
    }

    @Test func `remove deletes entry`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: storage, clock: clock)

        await cache.add(TestItem(id: "key1", value: "value1"), for: "key1")
        await cache.add(TestItem(id: "key2", value: "value2"), for: "key2")

        await cache.remove("key1")

        let count = await cache.count
        let removedItem = await cache["key1"]
        let remainingItem = await cache["key2"]

        #expect(count == 1)
        #expect(removedItem == nil)
        #expect(remainingItem != nil)
    }

    @Test func `remove nonexistent key does nothing`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: storage, clock: clock)

        await cache.add(TestItem(id: "key1", value: "value1"), for: "key1")
        await cache.remove("nonexistent")

        let count = await cache.count
        #expect(count == 1)
    }

    @Test func `clear removes all entries`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: storage, clock: clock)

        await cache.add(TestItem(id: "1", value: "first"), for: "1")
        await cache.add(TestItem(id: "2", value: "second"), for: "2")
        await cache.add(TestItem(id: "3", value: "third"), for: "3")

        await cache.clear()

        let isEmpty = await cache.isEmpty
        let count = await cache.count
        #expect(isEmpty)
        #expect(count == 0)
    }

    // MARK: - Batch Add and Subscript Tests

    @Test func `batch add multiple values`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: storage, clock: clock)

        await cache.add([
            ("a", TestItem(id: "a", value: "first")),
            ("b", TestItem(id: "b", value: "second")),
            ("c", TestItem(id: "c", value: "third"))
        ])

        let count = await cache.count
        let itemA = await cache["a"]
        let itemB = await cache["b"]
        let itemC = await cache["c"]

        #expect(count == 3)
        #expect(itemA?.value == "first")
        #expect(itemB?.value == "second")
        #expect(itemC?.value == "third")
    }

    // MARK: - EvictUntil Edge Cases

    @Test func `evict until zero clears cache`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: storage, clock: clock)

        await cache.add(TestItem(id: "1", value: "first"), for: "1")
        await cache.add(TestItem(id: "2", value: "second"), for: "2")

        let remaining = await cache.evictUntil(maxCount: 0)

        #expect(remaining == 0)
        let isEmpty = await cache.isEmpty
        #expect(isEmpty)
    }

    @Test func `evict until when under max returns count`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: storage, clock: clock)

        await cache.add(TestItem(id: "1", value: "first"), for: "1")
        await cache.add(TestItem(id: "2", value: "second"), for: "2")

        let remaining = await cache.evictUntil(maxCount: 10)

        #expect(remaining == 2)
    }

    // MARK: - Identifiable Extension Test

    @Test func `add identifiable uses id as key`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lru(threshold: 300), storageEngine: storage, clock: clock)

        let item = TestItem(id: "myId", value: "myValue")
        await cache.add(item)

        let retrieved = await cache["myId"]
        #expect(retrieved?.id == "myId")
        #expect(retrieved?.value == "myValue")
    }

    // MARK: - Typed Key Tests

    @Test func `enum key operations use the declared key type`() async {
        let storage = MemoryStorageEngine<TestKey, TestItem>()
        let cache = Cache(storageEngine: storage, clock: clock)

        await cache.add([
            (.first, TestItem(id: "1", value: "first")),
            (.second, TestItem(id: "2", value: "second"))
        ])
        await cache.add(TestItem(id: "3", value: "third"), for: .third)

        let keys = await cache.keys()
        let entry = await cache.entry(for: .first)
        let third = await cache[.third]

        #expect(Set(keys) == Set(TestKey.allCases))
        #expect(entry?.key == .first)
        #expect(entry?.value.value == "first")
        #expect(third?.value == "third")

        await cache.remove(.second)
        await cache.remove(.third)

        #expect(await cache[.second] == nil)
        #expect(await cache[.third] == nil)
        #expect(await cache.keys() == [.first])
    }

    @Test func `enum key participates in eviction`() async {
        let storage = MemoryStorageEngine<TestKey, TestItem>()
        let cache = Cache(policy: .fifo(threshold: 300), storageEngine: storage, clock: clock)

        await cache.add(TestItem(id: "1", value: "first"), for: .first)
        clock.advance(by: 1)
        await cache.add(TestItem(id: "2", value: "second"), for: .second)

        let remaining = await cache.evictUntil(maxCount: 1)

        #expect(remaining == 1)
        #expect(await cache[.first] == nil)
        #expect(await cache[.second]?.value == "second")
    }

    @Test func `identifiable value uses matching enum id`() async {
        let storage = MemoryStorageEngine<TestKey, KeyedTestItem>()
        let cache = Cache(storageEngine: storage, clock: clock)
        let item = KeyedTestItem(id: .second, value: "value")

        let entry = await cache.add(item)

        #expect(entry.key == .second)
        #expect(await cache[.second] == item)
    }

    // MARK: - LIFO Threshold Test (Corrected)

    @Test func `lifo eviction by threshold`() async {
        let storage = MemoryStorageEngine<String, TestItem>()
        let cache = Cache(policy: .lifo(threshold: 15.0), storageEngine: storage, clock: clock)

        // Add first two items
        await cache.add(TestItem(id: "1", value: "first"))
        clock.advance(by: 1)
        await cache.add(TestItem(id: "2", value: "second"))
        clock.advance(by: 15)
        await cache.add(TestItem(id: "3", value: "third"))

        // Evict expired (should remove items 1 and 2 since they're older than threshold)
        await cache.evictExpired()

        // Should have only item 3 remaining since it was added after the wait
        let count = await cache.count
        let lastItem = await cache["3"]
        #expect(count == 1)
        #expect(lastItem != nil)
    }
}
