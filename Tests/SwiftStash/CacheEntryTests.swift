import Foundation
@testable import SwiftStash
import Testing

struct CacheEntryTests {

    @Test func `init with key and value`() {
        let entry = CacheEntry(key: "testKey", value: "testValue")

        #expect(entry.key == "testKey")
        #expect(entry.value == "testValue")
        #expect(entry.accessCount == 0)
    }

    @Test func `init with all parameters`() {
        let creationDate = Date(timeIntervalSince1970: 1000)
        let lastAccessDate = Date(timeIntervalSince1970: 2000)

        let entry = CacheEntry(
            key: "testKey",
            value: "testValue",
            creation: creationDate,
            lastAccess: lastAccessDate
        )

        #expect(entry.key == "testKey")
        #expect(entry.value == "testValue")
        #expect(entry.creation == creationDate)
        #expect(entry.lastAccess == lastAccessDate)
    }

    @Test func `optional payload retains its declared type`() {
        let empty = CacheEntry<String, String?>(key: "empty", value: nil)
        let populated = CacheEntry<String, String?>(key: "populated", value: "value")
        #expect(empty.value == nil)
        #expect(populated.value == "value")
    }

    @Test func `update last access increments count`() {
        var entry = CacheEntry(key: "testKey", value: "testValue")

        #expect(entry.accessCount == 0)

        entry.updateLastAccess(at: entry.creation.addingTimeInterval(1))
        #expect(entry.accessCount == 1)

        entry.updateLastAccess(at: entry.creation.addingTimeInterval(2))
        #expect(entry.accessCount == 2)
    }

    @Test func `update last access updates date`() {
        var entry = CacheEntry(key: "testKey", value: "testValue")
        let accessDate = entry.lastAccess.addingTimeInterval(10)

        entry.updateLastAccess(at: accessDate)

        #expect(entry.lastAccess == accessDate)
        #expect(entry.creation < accessDate)
    }

    @Test func `init with key and value uses one date for creation and last access`() {
        let entry = CacheEntry(key: "testKey", value: "testValue")

        #expect(entry.creation == entry.lastAccess)
    }
}
