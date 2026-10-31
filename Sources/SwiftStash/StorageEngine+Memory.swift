import Foundation

/// A storage engine for caches that keep their entries in memory only.
///
/// The ``Cache`` itself holds its entries in memory; this engine persists nothing, so entries
/// last only as long as the cache. ``load()`` always returns an empty array, ``persist(_:)``
/// always succeeds, and ``delete(_:)``, ``delete(forKey:)``, and ``clear()`` have no effect.
///
/// Example:
/// ```swift
/// let engine = MemoryStorageEngine<MyKey, MyType>()
/// ```
public final class MemoryStorageEngine<KeyType: CacheKey, StoredType: Sendable>: StorageEngine {

    /// Creates a no-op storage engine.
    public init() {}

    /// Returns no entries.
    ///
    /// - Returns: An empty array.
    @discardableResult public func load() -> [CacheEntry<KeyType, StoredType>] {
        []
    }

    /// Does nothing.
    ///
    /// - Parameter entry: Ignored.
    public func delete(_: CacheEntry<KeyType, StoredType>) {}

    /// Does nothing.
    ///
    /// - Parameter key: Ignored.
    public func delete(forKey _: KeyType) {}

    /// Does nothing and reports success.
    ///
    /// - Parameter entry: Ignored.
    /// - Returns: Always `true`.
    @discardableResult public func persist(_: CacheEntry<KeyType, StoredType>) -> Bool {
        true
    }

    /// Does nothing.
    public func clear() {}

}
