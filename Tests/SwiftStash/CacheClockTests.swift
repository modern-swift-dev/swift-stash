import Foundation
import SwiftStash
import Testing

struct CacheClockTests {

    @Test func `manual clock starts at its initial date`() {
        let start = Date(timeIntervalSince1970: 1000)
        #expect(ManualClock(now: start).now == start)
    }

    @Test func `manual clock advances and sets`() {
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1000))

        clock.advance(by: 30)
        #expect(clock.now == Date(timeIntervalSince1970: 1030))

        clock.advance(by: -10)
        #expect(clock.now == Date(timeIntervalSince1970: 1020))

        clock.set(Date(timeIntervalSince1970: 5))
        #expect(clock.now == Date(timeIntervalSince1970: 5))
    }

    @Test func `manual clock does not move on its own`() async throws {
        let clock = ManualClock()
        let before = clock.now
        try await Task.sleep(for: .milliseconds(10))
        #expect(clock.now == before)
    }

    @Test func `system clock follows the system date`() async throws {
        let clock = SystemClock()
        #expect(abs(clock.now.timeIntervalSinceNow) < 1)

        let before = clock.now
        try await Task.sleep(for: .milliseconds(10))
        #expect(clock.now > before)
    }

    @Test func `cache timestamps entries with its clock`() async {
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1000))
        let cache = Cache(storageEngine: MemoryStorageEngine<String, String>(), clock: clock)

        let added = await cache.add("value", for: "key")
        #expect(added.creation == Date(timeIntervalSince1970: 1000))

        clock.advance(by: 5)
        let read = await cache.entry(for: "key")
        #expect(read?.creation == Date(timeIntervalSince1970: 1000))
        #expect(read?.lastAccess == Date(timeIntervalSince1970: 1005))
    }

    @Test func `caches with separate clocks expire independently`() async {
        let fastClock = ManualClock()
        let slowClock = ManualClock()
        let fast = Cache(policy: .fifo(threshold: 10), storageEngine: MemoryStorageEngine<String, String>(), clock: fastClock)
        let slow = Cache(policy: .fifo(threshold: 10), storageEngine: MemoryStorageEngine<String, String>(), clock: slowClock)
        await fast.add("value", for: "key")
        await slow.add("value", for: "key")

        fastClock.advance(by: 10)
        await fast.evictExpired()
        await slow.evictExpired()

        #expect(await fast.isEmpty)
        #expect(await slow.count == 1)
    }
}
