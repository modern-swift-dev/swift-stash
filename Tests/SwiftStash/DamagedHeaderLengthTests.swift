import Foundation
@testable import SwiftStash
import Testing

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// Entry files whose stated entry header length was damaged after they were written.
struct DamagedHeaderLengthTests {
    private let directories = TestDirectories()
    private let encryptionKey = SymmetricKey(size: .bits256)

    /// Lengths past the end of a small file, up to the largest one a file can state.
    private static let lengths: [UInt32] = [4096, 0x2000_0000, 0x7FFF_FFF7, 0x7FFF_FFFF, 0x8000_0000, 0xFFFF_FFFF]

    private func makeEngine(_ name: String, encrypted: Bool) -> DiskStorageEngine<String, String, TextDiskStorageSerializer> {
        DiskStorageEngine(directory: name, serializer: TextDiskStorageSerializer(), encryptionKey: encrypted ? encryptionKey : nil)
    }

    /// Persists an entry, then states another header length in its file.
    private func damage(_ url: URL, statingLength length: UInt32) throws -> Data {
        var data = try Data(contentsOf: url)
        withUnsafeBytes(of: length.bigEndian) { data.replaceSubrange(4 ..< 8, with: $0) }
        try data.write(to: url)
        return data
    }

    private func entryFile(in name: String) throws -> URL {
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        return try directory.appendingPathComponent(#require(FileManager.default.contentsOfDirectory(atPath: directory.path).first))
    }

    @Test(arguments: lengths, [false, true]) func `updating the entry header fails without changing the file`(length: UInt32, encrypted: Bool) throws {
        let name = directories.make("TestDamagedLengthUpdate")
        let engine = makeEngine(name, encrypted: encrypted)
        let entry = CacheEntry(key: "key", value: "value")
        #expect(engine.persist(entry))
        let url = try entryFile(in: name)
        let damaged = try damage(url, statingLength: length)

        #expect(!engine.persistMetadata(entry.metadata))
        #expect(throws: CocoaError(.fileReadCorruptFile)) {
            try EntryFileFormat(encryptionKey: encrypted ? encryptionKey : nil).overwriteHeader(of: url, with: EntryHeader(metadata: entry.metadata))
        }

        #expect(try Data(contentsOf: url) == damaged)
    }

    @Test(arguments: lengths, [false, true]) func `reading the file reports it as damaged`(length: UInt32, encrypted: Bool) throws {
        let name = directories.make("TestDamagedLengthRead")
        let engine = makeEngine(name, encrypted: encrypted)
        #expect(engine.persist(CacheEntry(key: "key", value: "value")))
        let url = try entryFile(in: name)
        _ = try damage(url, statingLength: length)

        let format = EntryFileFormat(encryptionKey: encrypted ? encryptionKey : nil)
        #expect(throws: CocoaError(.fileReadCorruptFile)) { try format.readHeader(of: url) }
        #expect(throws: CocoaError(.fileReadCorruptFile)) { try format.decodeFile(at: url) }

        #expect(engine.loadValue(for: "key") == nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
