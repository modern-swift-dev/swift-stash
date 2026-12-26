import Foundation
@testable import SwiftStash
import Testing

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

struct DirectoryRegistryTests {

    private let directories = TestDirectories()

    private enum OtherKey: String, CacheKey {
        case known
    }

    private func configuration(_ key: Any.Type = String.self, probe: String = "plain") -> DiskStorageConfiguration {
        DiskStorageConfiguration(
            keyType: ObjectIdentifier(key),
            valueType: ObjectIdentifier(String.self),
            serializerType: ObjectIdentifier(TextDiskStorageSerializer.self),
            fileNameProbe: probe
        )
    }

    @Test func `same configuration shares a directory`() {
        let registry = DirectoryRegistry()

        #expect(registry.claim("/cache", for: configuration()))
        #expect(registry.claim("/cache", for: configuration()))
    }

    @Test func `other configuration is refused while the directory is in use`() {
        let registry = DirectoryRegistry()

        #expect(registry.claim("/cache", for: configuration()))
        #expect(!registry.claim("/cache", for: configuration(OtherKey.self)))
        #expect(!registry.claim("/cache", for: configuration(probe: "encrypted")))
        #expect(registry.claim("/other", for: configuration(OtherKey.self)))
    }

    @Test func `directory is free once every claim is released`() {
        let registry = DirectoryRegistry()
        #expect(registry.claim("/cache", for: configuration()))
        #expect(registry.claim("/cache", for: configuration()))

        registry.release("/cache")
        #expect(!registry.claim("/cache", for: configuration(OtherKey.self)))

        registry.release("/cache")
        #expect(registry.claim("/cache", for: configuration(OtherKey.self)))
    }

    @Test func `released engine frees its directory`() {
        let name = directories.make("RegistryRelease")
        do {
            let engine = DiskStorageEngine(directory: name, serializer: TextDiskStorageSerializer())
            #expect(engine.persist(CacheEntry(key: "key", value: "value")))
        }

        let encrypted = DiskStorageEngine(
            directory: name,
            serializer: TextDiskStorageSerializer(),
            encryptionKey: SymmetricKey(size: .bits256)
        )
        #expect(encrypted.load().isEmpty)
    }

    @Test func `engines with encryption keys have different configurations`() {
        let plain = EntryFileFormat(encryptionKey: nil).fileName(for: "")
        let first = EntryFileFormat(encryptionKey: SymmetricKey(size: .bits256)).fileName(for: "")
        let second = EntryFileFormat(encryptionKey: SymmetricKey(size: .bits256)).fileName(for: "")

        #expect(Set([plain, first, second]).count == 3)
    }
}
