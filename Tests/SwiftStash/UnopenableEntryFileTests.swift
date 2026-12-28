import Foundation
@testable import SwiftStash
import Testing

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// Whether removing a file's permissions stops this process from reading it, which isn't the case for root.
private let removingPermissionsBlocksReading: Bool = {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("SwiftStashPermissionProbe-\(UUID().uuidString)")
    guard (try? Data("probe".utf8).write(to: url)) != nil else {
        return false
    }
    defer { try? FileManager.default.removeItem(at: url) }
    try? FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
    return (try? Data(contentsOf: url)) == nil
}()

/// Entry files the engine can't open, as with protected files while the device is locked.
///
/// Removing a file's permissions stands in for data protection, which also fails opening with a
/// "no permission" error.
@Suite(.enabled(if: removingPermissionsBlocksReading, "Removing permissions doesn't stop this process from reading files"))
struct UnopenableEntryFileTests {

    private let directories = TestDirectories()
    private let encryptionKey = SymmetricKey(size: .bits256)
    private let clock = ManualClock(now: Date(timeIntervalSince1970: 1000))

    private func engine(_ name: String, encrypted: Bool = false) -> DiskStorageEngine<String, String, TextDiskStorageSerializer> {
        DiskStorageEngine(directory: name, serializer: TextDiskStorageSerializer(), encryptionKey: encrypted ? encryptionKey : nil)
    }

    /// Persists an entry and returns the entry file it added.
    private func persist(key: String, value: String, in name: String, encrypted: Bool = false) throws -> URL {
        let engine = engine(name, encrypted: encrypted)
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        let before = try Set(FileManager.default.contentsOfDirectory(atPath: directory.path))
        #expect(engine.persist(CacheEntry(key: key, value: value, creation: clock.now, lastAccess: clock.now)))
        let added = try Set(FileManager.default.contentsOfDirectory(atPath: directory.path)).subtracting(before)
        return try directory.appendingPathComponent(#require(added.first))
    }

    /// Removes or restores the permissions of a file, as data protection does when the device locks or unlocks.
    private func setLocked(_ locked: Bool, file url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: locked ? 0 : 0o644], ofItemAtPath: url.path)
    }

    @Test(arguments: [false, true]) func `scans keep entry files that cannot be opened`(encrypted: Bool) throws {
        let name = directories.make("TestUnopenableScan")
        let file = try persist(key: "a", value: "one", in: name, encrypted: encrypted)
        _ = try persist(key: "b", value: "two", in: name, encrypted: encrypted)
        try setLocked(true, file: file)

        #expect(engine(name, encrypted: encrypted).load().map(\.key) == ["b"])
        #expect(FileManager.default.fileExists(atPath: file.path))

        try setLocked(false, file: file)
        #expect(engine(name, encrypted: encrypted).load().map(\.key).sorted() == ["a", "b"])
    }

    @Test(arguments: [false, true]) func `loading a value keeps an entry file that cannot be opened`(encrypted: Bool) throws {
        let name = directories.make("TestUnopenableValue")
        let file = try persist(key: "a", value: "one", in: name, encrypted: encrypted)
        let engine = engine(name, encrypted: encrypted)
        #expect(engine.loadMetadata()?.map(\.key) == ["a"])
        try setLocked(true, file: file)

        #expect(engine.loadValue(for: "a") == nil)
        #expect(FileManager.default.fileExists(atPath: file.path))

        try setLocked(false, file: file)
        #expect(engine.loadValue(for: "a") == "one")
    }

    @Test func `caches keep entry files they cannot open`() async throws {
        let name = directories.make("TestUnopenableCache")
        let file = try persist(key: "a", value: "one", in: name)
        _ = try persist(key: "b", value: "two", in: name)
        let cache = Cache(storageEngine: engine(name), clock: clock)
        #expect(await cache.count == 2)
        try setLocked(true, file: file)

        #expect(await cache["a"] == nil)
        #expect(await cache.keys() == ["b"])
        #expect(FileManager.default.fileExists(atPath: file.path))

        try setLocked(false, file: file)
        #expect(await Cache(storageEngine: engine(name), clock: clock)["a"] == "one")
    }

    @Test(arguments: [false, true]) func `removing a key deletes an entry file the cache could not open`(lockedBeforeLoading: Bool) async throws {
        let name = directories.make("TestUnopenableCacheRemoval")
        let file = try persist(key: "a", value: "one", in: name)
        let cache = Cache(storageEngine: engine(name), clock: clock)
        if !lockedBeforeLoading {
            #expect(await cache.count == 1)
        }
        try setLocked(true, file: file)
        #expect(await cache["a"] == nil)
        try setLocked(false, file: file)

        await cache.remove("a")

        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func `older legacy files do not replace an entry file that cannot be opened`() throws {
        let name = directories.make("TestUnopenableMigration")
        let date = Date(timeIntervalSince1970: 1000)
        let engine = engine(name)
        #expect(engine.persist(CacheEntry(key: "a", value: "new", creation: date, lastAccess: date)))
        let file = URL.swiftStashCacheDirectory.appendingPathComponent(name).appendingPathComponent("a".cacheEntryFileName)
        let legacy = #"{"key":"a","creation":500,"lastAccess":500,"value":"b2xk"}"#
        try Data(legacy.utf8).write(to: URL.swiftStashCacheDirectory.appendingPathComponent(name).appendingPathComponent("legacy.cache_entry"))
        try setLocked(true, file: file)

        _ = self.engine(name).load()

        try setLocked(false, file: file)
        #expect(self.engine(name).load().map(\.value) == ["new"])
    }

    /// Writes an entry file as earlier releases did, with a name that doesn't depend on its key's current file name.
    private func writeLegacyEntry(key: String, value: String, in name: String) throws -> URL {
        let directory = URL.swiftStashCacheDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("legacy-\(key).cache_entry")
        let json = #"{"key":"\#(key)","creation":1000,"lastAccess":1000,"value":"\#(Data(value.utf8).base64EncodedString())"}"#
        try Data(json.utf8).write(to: file)
        return file
    }

    @Test(arguments: [false, true]) func `a legacy file that could not be opened does not outlive its key`(replacing: Bool) async throws {
        let name = directories.make("TestUnopenableLegacy")
        let file = try writeLegacyEntry(key: "a", value: "old", in: name)
        let other = try writeLegacyEntry(key: "b", value: "other", in: name)
        try setLocked(true, file: file)
        try setLocked(true, file: other)
        let cache = Cache(storageEngine: engine(name), clock: clock)
        #expect(await cache.isEmpty)
        try setLocked(false, file: file)
        try setLocked(false, file: other)

        if replacing {
            await cache.add("new", for: "a")
        } else {
            await cache.remove("a")
        }

        #expect(!FileManager.default.fileExists(atPath: file.path))
        let reloaded = Cache(storageEngine: engine(name), clock: clock)
        #expect(await reloaded["a"] == (replacing ? "new" : nil))
        #expect(await reloaded["b"] == "other")
    }

    @Test func `a legacy file that cannot be opened is removed after its key once it can be`() async throws {
        let name = directories.make("TestUnopenableLegacyLater")
        let file = try writeLegacyEntry(key: "a", value: "old", in: name)
        try setLocked(true, file: file)
        let cache = Cache(storageEngine: engine(name), clock: clock)
        await cache.remove("a")
        #expect(FileManager.default.fileExists(atPath: file.path))
        try setLocked(false, file: file)

        await cache.add("value", for: "b")

        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test(arguments: [false, true]) func `a key added over its unopenable entry file is kept`(encrypted: Bool) async throws {
        let name = directories.make("TestUnopenableReplacement")
        let file = try persist(key: "a", value: "old", in: name, encrypted: encrypted)
        try setLocked(true, file: file)
        let cache = Cache(storageEngine: engine(name, encrypted: encrypted), clock: clock)

        await cache.add("new", for: "a")
        await cache.add("other", for: "b")
        await cache.remove("b")

        #expect(await Cache(storageEngine: engine(name, encrypted: encrypted), clock: clock)["a"] == "new")
    }

    @Test(arguments: [false, true]) func `a file that could not be deleted is deleted with its key's next removal`(replacing: Bool) throws {
        let name = directories.make("TestUndeletable")
        let date = Date(timeIntervalSince1970: 1000)
        let file = try writeLegacyEntry(key: "a", value: "old", in: name)
        let directory = file.deletingLastPathComponent()
        let engine = engine(name)
        // Without write permission, the directory's files can't be migrated or deleted.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        #expect(engine.loadMetadata()?.map(\.key) == ["a"])
        engine.delete(forKey: "a")
        #expect(FileManager.default.fileExists(atPath: file.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)

        if replacing {
            #expect(engine.persist(CacheEntry(key: "a", value: "new", creation: date, lastAccess: date)))
        } else {
            engine.delete(forKey: "a")
        }

        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func `a file that stays unreadable does not keep the others from being removed`() throws {
        let name = directories.make("TestUnopenableOthers")
        let files = try ["a", "b", "c", "d"].map { try writeLegacyEntry(key: $0, value: "old", in: name) }
        for file in files {
            try setLocked(true, file: file)
        }
        let engine = engine(name)
        #expect(engine.loadMetadata()?.isEmpty == true)
        for file in files.dropFirst() {
            try setLocked(false, file: file)
        }

        for key in ["b", "c", "d", "b"] {
            engine.delete(forKey: key)
        }

        #expect(files.map { FileManager.default.fileExists(atPath: $0.path) } == [true, false, false, false])
    }

    @Test func `clearing a directory that cannot be listed removes the files the engine knows`() throws {
        let name = directories.make("TestUnlistableClear")
        let known = try writeLegacyEntry(key: "a", value: "one", in: name)
        let unread = try writeLegacyEntry(key: "b", value: "two", in: name)
        try setLocked(true, file: unread)
        let directory = known.deletingLastPathComponent()
        let engine = engine(name)
        #expect(engine.loadMetadata()?.map(\.key) == ["a"])
        // The directory's files can be deleted, but not listed.
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: directory.path)

        engine.clear()

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func `entry files that cannot be opened can still be removed`() throws {
        let name = directories.make("TestUnopenableRemoval")
        let first = try persist(key: "a", value: "one", in: name)
        let second = try persist(key: "b", value: "two", in: name)
        try setLocked(true, file: first)
        try setLocked(true, file: second)
        let engine = engine(name)

        engine.delete(forKey: "a")
        #expect(!FileManager.default.fileExists(atPath: first.path))
        engine.clear()
        #expect(!FileManager.default.fileExists(atPath: second.path))
    }
}
