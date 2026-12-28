import Foundation
import SwiftStash
import Testing

/// How a cache uses a storage engine, as the protocol's documentation describes it.
struct StorageEngineContractTests {
    private static let date = Date(timeIntervalSince1970: 1000)

    /// Records the calls a cache makes, and loads the entries it's given.
    private final class RecordingEngine: StorageEngine, @unchecked Sendable {
        let stored: [CacheEntry<String, String>]
        let loadsLazily: Bool
        private(set) var calls: [String] = []

        init(stored: [CacheEntry<String, String>], loadsLazily: Bool) {
            self.stored = stored
            self.loadsLazily = loadsLazily
        }

        func load() -> [CacheEntry<String, String>] {
            calls.append("load")
            return stored
        }

        func loadMetadata() -> [CacheEntryMetadata<String>]? {
            calls.append("loadMetadata")
            return loadsLazily ? stored.map { CacheEntryMetadata(key: $0.key, creation: $0.creation, lastAccess: $0.lastAccess) } : nil
        }

        func loadValue(for key: String) -> String? {
            calls.append("loadValue \(key)")
            return stored.last { $0.key == key }?.value
        }

        func persist(_ entry: CacheEntry<String, String>) -> Bool {
            calls.append("persist \(entry.key)")
            return true
        }

        func delete(_ entry: CacheEntry<String, String>) {
            calls.append("delete \(entry.key)")
        }

        func delete(forKey key: String) {
            calls.append("delete \(key)")
        }

        func clear() {
            calls.append("clear")
        }
    }

    private func entry(_ key: String, _ value: String) -> CacheEntry<String, String> {
        CacheEntry(key: key, value: value, creation: Self.date, lastAccess: Self.date)
    }

    @Test(arguments: [false, true]) func `loading methods are called in order`(lazily: Bool) async {
        let engine = RecordingEngine(stored: [entry("a", "one")], loadsLazily: lazily)
        let cache = Cache(policy: .fifo(threshold: 300), storageEngine: engine, clock: ManualClock(now: Self.date))
        #expect(engine.calls.isEmpty)

        #expect(await cache["a"] == "one")
        #expect(await cache["a"] == "one")

        #expect(engine.calls == (lazily ? ["loadMetadata", "loadValue a"] : ["loadMetadata", "load"]))
    }

    @Test(arguments: [false, true]) func `the last of several loaded entries with a key wins`(lazily: Bool) async {
        let engine = RecordingEngine(stored: [entry("a", "first"), entry("a", "last")], loadsLazily: lazily)
        let cache = Cache(policy: .fifo(threshold: 300), storageEngine: engine, clock: ManualClock(now: Self.date))

        #expect(await cache.count == 1)
        #expect(await cache["a"] == "last")
    }

    @Test func `an entry evicted as it is added is deleted without being persisted`() async {
        let engine = RecordingEngine(stored: [], loadsLazily: true)
        let cache = Cache(storageEngine: engine, clock: ManualClock(now: Self.date), costLimit: CostLimit(maxCost: 1) { $0.count })

        await cache.add("value", for: "a")

        #expect(engine.calls == ["loadMetadata", "delete a"])
    }

    #if os(macOS) || os(Linux)
        /// An engine that returns entry metadata, but whose author forgot to load values.
        private final class MetadataOnlyEngine: StorageEngine {
            func load() -> [CacheEntry<String, String>] {
                []
            }

            func loadMetadata() -> [CacheEntryMetadata<String>]? {
                [CacheEntryMetadata(key: "key", creation: Date(), lastAccess: Date())]
            }

            func persist(_: CacheEntry<String, String>) -> Bool {
                true
            }

            func delete(_: CacheEntry<String, String>) {}
            func delete(forKey _: String) {}
            func clear() {}
        }

        @Test func `returning metadata without loading values stops the process`() async {
            let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                _ = await Cache(storageEngine: MetadataOnlyEngine())["key"]
            }
            expectMessage("must also implement loadValue(for:)", in: result)
        }
    #endif
}
