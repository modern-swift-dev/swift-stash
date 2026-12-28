import Foundation
import SwiftStash
import Testing

/// Caches whose clock moves back, as when a device date set ahead is corrected.
struct ClockMovingBackTests {
    private let clock = ManualClock(now: Date(timeIntervalSince1970: 1_746_364_519))
    private let directories = TestDirectories()

    private static let policies: [EvictionPolicy] = [.fifo(threshold: 300), .lifo(threshold: 300), .lru(threshold: 300)]
    private static let orderedPolicies: [EvictionPolicy] = [.fifo(threshold: 300), .lru(threshold: 300)]

    private func makeCache(
        _ directory: String,
        policy: EvictionPolicy,
        maxCount: Int? = nil,
        costLimit: CostLimit<String>? = nil
    ) -> Cache<DiskStorageEngine<String, String, TextDiskStorageSerializer>> {
        Cache(
            policy: policy,
            storageEngine: DiskStorageEngine(directory: directory, serializer: TextDiskStorageSerializer()),
            clock: clock,
            maxCount: maxCount,
            costLimit: costLimit
        )
    }

    @Test(arguments: orderedPolicies, [false, true])
    func `a full cache keeps new entries`(policy: EvictionPolicy, limitsCost: Bool) async {
        let directory = directories.make("TestClockBackFull")
        let cache = makeCache(
            directory,
            policy: policy,
            maxCount: limitsCost ? nil : 2,
            costLimit: limitsCost ? CostLimit(maxCost: 2) { $0.count } : nil
        )
        await cache.add([("old 1", "x"), ("old 2", "x")])

        clock.advance(by: -3600)
        for key in ["c", "b", "a"] {
            await cache.add("x", for: key)
            #expect(await cache[key] == "x")
            clock.advance(by: 1)
        }

        #expect(await cache.keys().sorted() == ["a", "b"])
    }

    @Test(arguments: orderedPolicies)
    func `a full cache keeps new entries when some are dated slightly ahead`(policy: EvictionPolicy) async {
        let cache = makeCache(directories.make("TestClockBackPartly"), policy: policy, maxCount: 1)
        await cache.add("x", for: "z")

        clock.advance(by: -30)
        await cache.add("x", for: "a")

        #expect(await cache.keys() == ["a"])
    }

    @Test(arguments: policies, [false, true])
    func `entries dated ahead expire`(policy: EvictionPolicy, reloading: Bool) async {
        let directory = directories.make("TestClockBackExpiry")
        var cache = makeCache(directory, policy: policy)
        await cache.add("value", for: "read")
        await cache.add("value", for: "evicted")

        clock.advance(by: -61)
        if reloading {
            cache = makeCache(directory, policy: policy)
        }

        #expect(await !cache.contains("read"))
        #expect(await cache["read"] == nil)
        await cache.evictExpired()
        #expect(await cache.isEmpty)
        #expect(await makeCache(directory, policy: policy).isEmpty)
    }

    @Test(arguments: [EvictionPolicy.fifo(threshold: .infinity), .lifo(threshold: .infinity), .lru(threshold: .infinity)], [false, true])
    func `entries dated ahead do not outlive their own lifetime`(policy: EvictionPolicy, reloading: Bool) async {
        let directory = directories.make("TestClockBackLifetime")
        var cache = makeCache(directory, policy: policy)
        await cache.add("value", for: "key", expiresAfter: 10)

        clock.advance(by: -3600)
        if reloading {
            cache = makeCache(directory, policy: policy)
        }

        #expect(await cache["key"] == nil)
    }

    @Test(arguments: policies) func `entries dated ahead do not return once the clock catches up`(policy: EvictionPolicy) async {
        let cache = makeCache(directories.make("TestClockBackCatchUp"), policy: policy)
        await cache.add("value", for: "key")

        clock.advance(by: -3600)
        await cache.add("value", for: "other")
        clock.advance(by: 3600)

        #expect(await !cache.contains("key"))
    }

    @Test(arguments: policies, [false, true])
    func `small corrections keep fresh entries`(policy: EvictionPolicy, reloading: Bool) async {
        let directory = directories.make("TestClockBackSmall")
        var cache = makeCache(directory, policy: policy)
        await cache.add("value", for: "key", expiresAfter: 100)

        clock.advance(by: -60)
        if reloading {
            cache = makeCache(directory, policy: policy)
        }

        #expect(await cache["key"] == "value")
        clock.advance(by: 160)
        #expect(await cache["key"] == nil)
    }

    @Test(arguments: [-20.0, -3600]) func `an LRU read is persisted and its entry is evicted last`(move: TimeInterval) async {
        let directory = directories.make("TestClockBackRead")
        let cache = makeCache(directory, policy: .lru(threshold: 10000))
        // Stored an hour earlier, so a large move back doesn't date them ahead.
        await cache.add("value", for: "a")
        clock.advance(by: 1)
        await cache.add("value", for: "b")
        clock.advance(by: 3700)
        if move == -20 {
            #expect(await cache["b"] == "value")
        }

        clock.advance(by: move)
        #expect(await cache["a"] == "value")

        let reloaded = makeCache(directory, policy: .lru(threshold: 10000))
        for cache in [cache, reloaded] {
            await cache.evictUntil(maxCount: 1)
            #expect(await cache.keys() == ["a"])
        }
    }
}
