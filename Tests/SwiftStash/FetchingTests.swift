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

    @Test func cachedValuesAreReturnedWithoutFetching() async throws {
        let cache = makeCache()
        await cache.add("cached", for: "key")

        let value = try await cache.value(for: "key") { Issue.record("Unexpected fetch"); return "fetched" }

        #expect(value == "cached")
    }

    @Test func missingValuesAreFetchedAndAdded() async throws {
        let cache = makeCache()
        let gate = FetchGate()
        await gate.open()

        #expect(try await cache.value(for: "key") { await gate.fetch("fetched") } == "fetched")
        #expect(try await cache.value(for: "key") { await gate.fetch("again") } == "fetched")

        #expect(await gate.fetchCount == 1)
        #expect(await cache["key"] == "fetched")
    }

    @Test func expiredValuesAreFetchedAgain() async throws {
        let cache = makeCache()
        await cache.add("old", for: "key", expiresAfter: 10)
        clock.advance(by: 10)

        #expect(try await cache.value(for: "key", expiresAfter: 5) { "new" } == "new")
        clock.advance(by: 5)
        #expect(await cache["key"] == nil)
    }

    @Test func concurrentCallsShareOneFetch() async throws {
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

    @Test func failedFetchesAddNothingAndAreRetried() async throws {
        let cache = makeCache()

        await #expect(throws: FetchError()) {
            try await cache.value(for: "key") { throw FetchError() }
        }
        #expect(await cache.contains("key") == false)

        #expect(try await cache.value(for: "key") { "fetched" } == "fetched")
    }
}
