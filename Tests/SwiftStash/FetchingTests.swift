import Foundation
import SwiftStash
import Testing

/// Counts fetches and holds them until released.
private actor FetchGate {
    private(set) var fetchCount = 0
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func fetch(_ value: String) async -> String {
        fetchCount += 1
        if !isOpen {
            await withCheckedContinuation { waiters.append($0) }
        }
        return value
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

private struct FetchError: Error, Equatable {}

struct FetchingTests {
    private let clock = ManualClock(now: Date(timeIntervalSince1970: 1000))

    private func makeCache() -> Cache<MemoryStorageEngine<String, String>> {
        Cache(policy: .lru(threshold: 300), storageEngine: MemoryStorageEngine(), clock: clock)
    }

    @Test func `cached values are returned without fetching`() async throws {
        let cache = makeCache()
        await cache.add("cached", for: "key")

        let value = try await cache.value(for: "key") { Issue.record("Unexpected fetch"); return "fetched" }

        #expect(value == "cached")
    }

    @Test func `missing values are fetched and added`() async throws {
        let cache = makeCache()
        let gate = FetchGate()
        await gate.open()

        #expect(try await cache.value(for: "key") { await gate.fetch("fetched") } == "fetched")
        #expect(try await cache.value(for: "key") { await gate.fetch("again") } == "fetched")

        #expect(await gate.fetchCount == 1)
        #expect(await cache["key"] == "fetched")
    }

    @Test func `expired values are fetched again`() async throws {
        let cache = makeCache()
        await cache.add("old", for: "key", expiresAfter: 10)
        clock.advance(by: 10)

        #expect(try await cache.value(for: "key", expiresAfter: 5) { "new" } == "new")
        clock.advance(by: 5)
        #expect(await cache["key"] == nil)
    }

    @Test func `concurrent calls share one fetch`() async throws {
        let cache = makeCache()
        let gate = FetchGate()

        let values = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0 ..< 10 {
                group.addTask { try await cache.value(for: "key") { await gate.fetch("fetched") } }
            }
            try await Task.sleep(for: .milliseconds(100))
            await gate.open()
            return try await group.reduce(into: []) { $0.append($1) }
        }

        #expect(values == Array(repeating: "fetched", count: 10))
        #expect(await gate.fetchCount == 1)
    }

    /// Starts a fetch for "key" and waits until it's in progress.
    private func startFetch(
        of value: String,
        in cache: Cache<MemoryStorageEngine<String, String>>,
        gate: FetchGate
    ) async -> Task<String, any Error> {
        let task = Task { try await cache.value(for: "key") { await gate.fetch(value) } }
        // Give up after five seconds, so a fetch that never starts fails the test instead of hanging it.
        for _ in 0 ..< 500 where await gate.fetchCount == 0 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(await gate.fetchCount == 1)
        return task
    }

    @Test func `a value added during a fetch is kept`() async throws {
        let cache = makeCache()
        let gate = FetchGate()
        let fetching = await startFetch(of: "fetched", in: cache, gate: gate)

        await cache.add("added", for: "key")
        await gate.open()

        #expect(try await fetching.value == "fetched")
        #expect(await cache["key"] == "added")
    }

    @Test(arguments: [false, true]) func `a value fetched while its key is removed is not added`(clearing: Bool) async throws {
        let cache = makeCache()
        let gate = FetchGate()
        let fetching = await startFetch(of: "fetched", in: cache, gate: gate)

        if clearing {
            await cache.clear()
        } else {
            await cache.remove("key")
        }
        await gate.open()

        #expect(try await fetching.value == "fetched")
        #expect(await cache["key"] == nil)
    }

    @Test func `a fetch started after a removal replaces the earlier fetch`() async throws {
        let cache = makeCache()
        let earlierGate = FetchGate()
        let laterGate = FetchGate()
        let earlier = await startFetch(of: "earlier", in: cache, gate: earlierGate)
        await cache.remove("key")
        let later = await startFetch(of: "later", in: cache, gate: laterGate)

        // The earlier fetch completes first and must not end the later one.
        await earlierGate.open()
        #expect(try await earlier.value == "earlier")
        #expect(await cache["key"] == nil)
        await laterGate.open()

        #expect(try await later.value == "later")
        #expect(await cache["key"] == "later")
    }

    @Test func `failed fetches add nothing and are retried`() async throws {
        let cache = makeCache()

        await #expect(throws: FetchError()) {
            try await cache.value(for: "key") { throw FetchError() }
        }
        #expect(await cache.contains("key") == false)

        #expect(try await cache.value(for: "key") { "fetched" } == "fetched")
    }
}
