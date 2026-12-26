import Foundation
@testable import SwiftStash
import Testing

@Suite(.serialized) struct TextDiskStorageSerializerTests {

    @Test func `serialize and deserialize UTF-8`() throws {
        let serializer = TextDiskStorageSerializer()
        let original = "Hello, World!"

        let data = try serializer.serialize(original)
        let deserialized = try serializer.deserialize(data)

        #expect(deserialized == original)
    }

    @Test func `serialize and deserialize unicode`() throws {
        let serializer = TextDiskStorageSerializer()
        let original = "Hello, 世界! 🌍"

        let data = try serializer.serialize(original)
        let deserialized = try serializer.deserialize(data)

        #expect(deserialized == original)
    }

    @Test func `serialize empty string`() throws {
        let serializer = TextDiskStorageSerializer()
        let original = ""

        let data = try serializer.serialize(original)
        let deserialized = try serializer.deserialize(data)

        #expect(deserialized == original)
    }

    @Test func `deserialize with different encoding`() throws {
        let serializer = TextDiskStorageSerializer(encoding: .ascii)
        let original = "Hello"

        let data = try serializer.serialize(original)
        let deserialized = try serializer.deserialize(data)

        #expect(deserialized == original)
    }

    @Test func `serialize unrepresentable characters throws`() {
        let serializer = TextDiskStorageSerializer(encoding: .ascii)

        #expect(throws: TextDiskStorageSerializerError.unrepresentableValue(encoding: .ascii)) {
            try serializer.serialize("🌍")
        }
    }
}
