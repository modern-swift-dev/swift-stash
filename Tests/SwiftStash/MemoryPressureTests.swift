import Foundation
@testable import SwiftStash
import Testing

#if canImport(Darwin)

    struct MemoryPressureTests {
        private let directories = TestDirectories()

        @Test func cachesThatLoadValuesOnDemandObserveMemoryPressure() async {
            let cache = Cache(storageEngine: DiskStorageEngine(directory: directories.make("TestMemoryPressure"), serializer: TextDiskStorageSerializer()))
            #expect(await cache.observesMemoryPressure == false)

            _ = await cache.count

            #expect(await cache.observesMemoryPressure)
        }

        @Test func memoryOnlyCachesDoNotObserveMemoryPressure() async {
            let cache = Cache(storageEngine: MemoryStorageEngine<String, String>())

            _ = await cache.count

            #expect(await cache.observesMemoryPressure == false)
        }

        @Test func observingMemoryPressureDoesNotRetainTheCache() async {
            weak var released: Cache<DiskStorageEngine<String, String, TextDiskStorageSerializer>>?
            do {
                let cache = Cache(storageEngine: DiskStorageEngine(directory: directories.make("TestMemoryPressureRelease"), serializer: TextDiskStorageSerializer()))
                await cache.add("value", for: "key")
                #expect(await cache.observesMemoryPressure)
                released = cache
            }

            #expect(released == nil)
        }
    }

#endif
