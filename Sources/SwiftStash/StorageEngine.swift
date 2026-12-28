import Foundation

/// Defines the persistence operations used by a cache.
///
/// A storage engine loads entries, persists individual entries, removes individual
/// entries, and clears its contents. Implementations define their own error-handling
/// behavior; this protocol does not require operations to throw.
public protocol StorageEngine {

    /// The key type used to identify stored values.
    associatedtype KeyType: CacheKey

    /// The cache value type stored by this engine.
    associatedtype StoredType: Sendable

    /// Loads the entries currently available from storage.
    ///
    /// - Returns: The entries loaded by the implementation. The order is implementation-defined.
    @discardableResult func load() -> [CacheEntry<KeyType, StoredType>]

    /// Removes an entry from storage.
    ///
    /// - Parameter entry: The entry whose stored representation should be removed.
    func delete(_ entry: CacheEntry<KeyType, StoredType>)

    /// Persists an entry to storage.
    ///
    /// When adding an entry fails, the cache keeps its value in memory and calls
    /// ``delete(forKey:)``, so storage doesn't keep an older value for the key.
    ///
    /// - Parameter entry: The entry to persist.
    /// - Returns: `true` when the implementation reports that persistence succeeded;
    ///   otherwise, `false`.
    @discardableResult func persist(_ entry: CacheEntry<KeyType, StoredType>) -> Bool

    /// Removes all entries managed by the storage engine.
    func clear()

    /// Loads the metadata of the stored entries without their values.
    ///
    /// Implement this method and ``loadValue(for:)`` to let a cache
    /// load values on demand instead of reading every value when it's first used.
    ///
    /// - Returns: The metadata of the stored entries, or `nil` when the engine loads
    ///   values only through ``load()``. The default implementation returns `nil`.
    func loadMetadata() -> [CacheEntryMetadata<KeyType>]?

    /// Loads the value stored for a key.
    ///
    /// A cache calls this method only when ``loadMetadata()`` returns a non-`nil` value.
    /// When this method returns `nil`, the cache forgets the entry without deleting it from
    /// storage. Remove a stored entry that can't be read before returning, and keep one that's
    /// only temporarily unavailable.
    ///
    /// - Parameter key: The key of the entry whose value to load.
    /// - Returns: The stored value, or `nil` when it's missing or can't be read.
    ///   The default implementation returns `nil`.
    func loadValue(for key: KeyType) -> StoredType?

    /// Removes the entry for a key from storage.
    ///
    /// A cache calls this method instead of ``delete(_:)`` to remove an entry whose value
    /// it hasn't loaded, which happens only when ``loadMetadata()`` returns a non-`nil` value,
    /// when ``persist(_:)`` fails for an added entry, and when removing a key it holds no entry for.
    /// There's no default implementation, so an engine that loads values on demand can't
    /// leave removed entries in storage by omitting it.
    ///
    /// - Parameter key: The key of the entry to remove.
    func delete(forKey key: KeyType)

    /// Persists an entry's updated metadata, such as its last-access date, without rewriting its value.
    ///
    /// With the LRU policy, a cache calls this method after a read, at most once per entry every
    /// 1% of the policy's threshold, up to once a minute. When it returns `false`,
    /// the cache persists the whole entry with ``persist(_:)`` instead.
    ///
    /// With any policy, a cache with a cost limit also calls this method while loading its entries, to
    /// store the costs it computed for entries stored without one. When it returns `false`, the
    /// next cache computes them again.
    ///
    /// - Parameter metadata: The updated metadata of a stored entry.
    /// - Returns: `true` when the metadata was persisted; `false` when the engine can't persist
    ///   metadata alone or the write failed. The default implementation returns `false`.
    @discardableResult func persistMetadata(_ metadata: CacheEntryMetadata<KeyType>) -> Bool
}

public extension StorageEngine {

    /// Returns `nil`, so caches load values through ``load()``.
    func loadMetadata() -> [CacheEntryMetadata<KeyType>]? {
        nil
    }

    /// Returns `nil`.
    func loadValue(for _: KeyType) -> StoredType? {
        nil
    }

    /// Returns `false`, so caches persist whole entries.
    func persistMetadata(_: CacheEntryMetadata<KeyType>) -> Bool {
        false
    }
}
