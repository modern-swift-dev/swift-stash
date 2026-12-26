import Foundation
@testable import SwiftStash
import Testing

@Suite(.serialized) struct JsonDiskStorageSerializerTests {

    private struct TestCodable: Codable, Equatable {
        let name: String
        let value: Int
    }

    @Test func `serialize and deserialize`() throws {
        let serializer = JsonDiskStorageSerializer<TestCodable>()
        let original = TestCodable(name: "test", value: 42)

        let data = try serializer.serialize(original)
        let deserialized = try serializer.deserialize(data)

        #expect(deserialized == original)
    }

    @Test func `serialize string`() throws {
        let serializer = JsonDiskStorageSerializer<String>()
        let original = "Hello, World!"

        let data = try serializer.serialize(original)
        let deserialized = try serializer.deserialize(data)

        #expect(deserialized == original)
    }

    @Test func `serialize array`() throws {
        let serializer = JsonDiskStorageSerializer<[Int]>()
        let original = [1, 2, 3, 4, 5]

        let data = try serializer.serialize(original)
        let deserialized = try serializer.deserialize(data)

        #expect(deserialized == original)
    }

    @Test func `deserialize invalid data returns nil`() throws {
        let serializer = JsonDiskStorageSerializer<TestCodable>()
        let invalidData = Data("not json".utf8)

        #expect(throws: Error.self) {
            _ = try serializer.deserialize(invalidData)
        }
    }
}
