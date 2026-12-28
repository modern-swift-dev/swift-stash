import Foundation
import SwiftStash
import Testing

/// Settings that a cache or its storage engine can't work with.
struct InvalidSettingsTests {
    private let clock = ManualClock(now: Date(timeIntervalSince1970: 1000))

    @Test(arguments: [0, -1, -TimeInterval.infinity]) func `lifetimes and thresholds that are not positive expire entries at once`(value: TimeInterval) async {
        let shortLived = Cache(storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
        await shortLived.add("value", for: "key", expiresAfter: value)
        #expect(await shortLived["key"] == nil)

        for policy in [EvictionPolicy.fifo(threshold: value), .lifo(threshold: value), .lru(threshold: value)] {
            let cache = Cache(policy: policy, storageEngine: MemoryStorageEngine<String, String>(), clock: clock)
            await cache.add("value", for: "key")
            #expect(await cache["key"] == nil)
        }
    }

    // Exit tests aren't available on the other platforms.
    #if os(macOS) || os(Linux)
        @Test func `a lifetime that is not a number stops the process`() async {
            let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                let cache = Cache(storageEngine: MemoryStorageEngine<String, String>())
                await cache.add("value", for: "key", expiresAfter: .nan)
            }
            expectMessage("lifetime must be a number", in: result)
        }

        @Test func `a batch lifetime that is not a number stops the process`() async {
            let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                let cache = Cache(storageEngine: MemoryStorageEngine<String, String>())
                await cache.add([("key", "value")], expiresAfter: .nan)
            }
            expectMessage("lifetime must be a number", in: result)
        }

        @Test func `a fetched value's lifetime that is not a number stops the process before fetching`() async {
            let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                let cache = Cache(storageEngine: MemoryStorageEngine<String, String>())
                _ = try await cache.value(for: "key", expiresAfter: .nan) { exit(EXIT_SUCCESS) }
            }
            expectMessage("lifetime must be a number", in: result)
        }

        @Test func `a threshold that is not a number stops the process`() async {
            let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                _ = Cache(policy: .fifo(threshold: .nan), storageEngine: MemoryStorageEngine<String, String>())
            }
            expectMessage("threshold must be a number", in: result)
        }

        @Test func `atomic writing without overwriting stops the process`() async {
            let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                _ = DiskStorageEngine(
                    directory: FileManager.default.temporaryDirectory,
                    keyType: String.self,
                    serializer: TextDiskStorageSerializer(),
                    options: [.atomic, .withoutOverwriting]
                )
            }
            expectMessage("can't be combined", in: result)
        }
    #endif
}
