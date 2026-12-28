import Foundation
@testable import SwiftStash
import Testing

private struct SerializationError: Error {}

/// A UTF-8 serializer that fails while told to, as disk writes do when the disk is full.
private final class FailingSerializer: DiskStorageSerializer, @unchecked Sendable {
    private let lock = NSLock()
    private var fails = false

    func setFails(_ fails: Bool) {
        lock.withLock { self.fails = fails }
    }

    func serialize(_ value: String) throws -> Data {
        guard !lock.withLock({ fails }) else {
            throw SerializationError()
        }
        return Data(value.utf8)
    }

    func deserialize(_ data: Data) throws -> String? {
        String(data: data, encoding: .utf8)
    }
}

/// Entries whose values the storage engine failed to persist.
struct FailedPersistenceTests {
    private let clock = ManualClock(now: Date(timeIntervalSince1970: 1000))
    private let directories = TestDirectories()
    private let serializer = FailingSerializer()

    private func makeCache(_ directory: String) -> Cache<DiskStorageEngine<String, String, FailingSerializer>> {
        Cache(policy: .lru(threshold: 300), storageEngine: DiskStorageEngine(directory: directory, serializer: serializer), clock: clock)
    }

    @Test func `unloading keeps values that were not persisted`() async {
        let cache = makeCache(directories.make("TestFailedPersistenceUnload"))
        await cache.add("old", for: "replaced")
        serializer.setFails(true)
        await cache.add("new", for: "replaced")
        await cache.add([("added", "value")])

        await cache.unloadValues()

        #expect(await cache["replaced"] == "new")
        #expect(await cache["added"] == "value")
    }

    @Test func `a replaced value is not reloaded`() async {
        let directory = directories.make("TestFailedPersistenceReload")
        let cache = makeCache(directory)
        await cache.add([("one", "old"), ("two", "old")])
        serializer.setFails(true)

        await cache.add("new", for: "one")
        await cache.add([("two", "new")])

        #expect(await makeCache(directory).isEmpty)
    }

    @Test func `an LRU read persists a value that was not persisted`() async {
        let directory = directories.make("TestFailedPersistenceRetry")
        let cache = makeCache(directory)
        serializer.setFails(true)
        await cache.add("value", for: "key")
        serializer.setFails(false)
        clock.advance(by: 5)

        #expect(await cache["key"] == "value")

        #expect(await makeCache(directory)["key"] == "value")
    }

    @Test func `unloading keeps a value that a read could not persist again`() async throws {
        let directory = directories.make("TestFailedPersistenceRewrite")
        let file = URL.swiftStashCacheDirectory.appendingPathComponent(directory).appendingPathComponent("key".cacheEntryFileName)
        let cache = makeCache(directory)
        await cache.add("value", for: "key")

        // The system purges the file, and the read can't write it again.
        try FileManager.default.removeItem(at: file)
        serializer.setFails(true)
        clock.advance(by: 5)
        #expect(await cache["key"] == "value")
        await cache.unloadValues()
        #expect(await cache["key"] == "value")

        // Once a read persists the value, it can be unloaded, so it's lost with its file.
        serializer.setFails(false)
        clock.advance(by: 5)
        #expect(await cache["key"] == "value")
        await cache.unloadValues()
        try FileManager.default.removeItem(at: file)
        #expect(await cache["key"] == nil)
    }
}
