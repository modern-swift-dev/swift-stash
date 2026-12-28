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

    /// Text that some encodings convert without reporting an error, but can't restore.
    private static let lossyText: [(encoding: String.Encoding, text: String)] = [
        (.utf8, "\u{FEFF}text"),
        (.nonLossyASCII, "café"),
        (.shiftJIS, "¢5 − £3")
    ]

    /// The Symbol encoding is left out because Foundation crashes when it converts a one-character
    /// string to it on x86_64 Linux.
    private static let encodings: [String.Encoding] = [
        .ascii, .utf8, .utf16, .utf16BigEndian, .utf16LittleEndian, .utf32, .utf32BigEndian, .utf32LittleEndian,
        .isoLatin1, .isoLatin2, .macOSRoman, .nextstep, .nonLossyASCII,
        .japaneseEUC, .shiftJIS, .iso2022JP,
        .windowsCP1250, .windowsCP1251, .windowsCP1252, .windowsCP1253, .windowsCP1254
    ]

    @Test(arguments: encodings) func `text is stored only when it can be restored`(encoding: String.Encoding) throws {
        let serializer = TextDiskStorageSerializer(encoding: encoding)
        let texts = Self.lossyText.map(\.text) + [
            "", "Hello", "caf\u{E9}", "cafe\u{301}", "\u{FEFF}", "\u{FEFF}\u{FEFF}text", "te\u{FEFF}xt", "\\ ~ \\u00e9 \\351",
            "Привет", "こんにちは 〜 ～", "日本語", "🌍", "a\r\nb\0c"
        ]
        for text in texts {
            do {
                let data = try serializer.serialize(text)
                #expect(try serializer.deserialize(data) == text)
            } catch {
                #expect(error as? TextDiskStorageSerializerError == .unrepresentableValue(encoding: encoding))
            }
        }
    }

    @Test(arguments: [String.Encoding.utf8, .utf16, .utf32, .isoLatin1]) func `ordinary text is stored`(encoding: String.Encoding) throws {
        let serializer = TextDiskStorageSerializer(encoding: encoding)
        let text = "Un café à 5 £, déjà payé\n"
        #expect(try serializer.deserialize(serializer.serialize(text)) == text)
    }

    @Test func `UTF-8 text starting with a byte order mark is rejected`() {
        #expect(throws: TextDiskStorageSerializerError.unrepresentableValue(encoding: .utf8)) {
            try TextDiskStorageSerializer().serialize("\u{FEFF}text")
        }
    }

    @Test(arguments: lossyText) func `caches return text as it was added`(encoding: String.Encoding, text: String) async {
        let directories = TestDirectories()
        let cache = Cache(storageEngine: DiskStorageEngine(
            directory: directories.make("TestLossyText"),
            serializer: TextDiskStorageSerializer(encoding: encoding)
        ))
        await cache.add(text, for: "key")

        await cache.unloadValues()

        #expect(await cache["key"] == text)
    }
}
