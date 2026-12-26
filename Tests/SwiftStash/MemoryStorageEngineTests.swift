import Foundation
@testable import SwiftStash
import Testing

struct MemoryStorageEngineTests {

    @Test func `load returns empty array`() {
        let engine = MemoryStorageEngine<String, String>()
        let entries = engine.load()
        #expect(entries.isEmpty)
    }

    @Test func `persist returns true`() {
        let engine = MemoryStorageEngine<String, String>()
        let entry = CacheEntry(key: "key", value: "value")
        let result = engine.persist(entry)
        #expect(result == true)
    }

    @Test func `delete does not throw`() {
        let engine = MemoryStorageEngine<String, String>()
        let entry = CacheEntry(key: "key", value: "value")
        engine.delete(entry)
        // Should complete without error
    }

    @Test func `clear does not throw`() {
        let engine = MemoryStorageEngine<String, String>()
        engine.clear()
        // Should complete without error
    }
}
