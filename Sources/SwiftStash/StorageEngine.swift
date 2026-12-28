import Foundation

/// Defines the persistence operations used by a cache.
///
/// A storage engine loads entries, persists individual entries, removes individual
/// entries, and clears its contents. Implementations define their own error-handling
/// behavior; this protocol does not require operations to throw.
///
/// ## When a cache calls its storage engine
///
/// A ``Cache`` makes every call on its own queue, one at a time, so an engine used by a single cache
/// needs no synchronization and its operations can block. It makes the first call when the cache is
/// first used, in this order:
/// 1. ``loadMetadata()``, once.
/// 2. ``load()``, once, only if ``loadMetadata()`` returned `nil`.
///
/// The other methods follow as the cache is used. If ``loadMetadata()`` returned metadata, the cache
/// calls ``loadValue(for:)`` whenever it needs a value it doesn't hold in memory, which can be during
/// loading to compute the costs of a ``CostLimit``.
///
/// ## Loading values on demand
///
/// ``loadMetadata()``, ``loadValue(for:)``, and ``persistMetadata(_:)`` have default implementations. A method
/// whose signature differs even slightly from the requirement is a separate method: it compiles without
/// a warning, and the cache uses the default implementation instead. Use these signatures exactly,
/// with your engine's types in place of `KeyType` and `StoredType`:
/// ```swift
/// func loadMetadata() -> [CacheEntryMetadata<KeyType>]?
/// func loadValue(for key: KeyType) -> StoredType?
/// func persistMetadata(_ metadata: CacheEntryMetadata<KeyType>) -> Bool
/// ```
public protocol StorageEngine {

    /// The key type used to identify stored values.
    associatedtype KeyType: CacheKey

    /// The cache value type stored by this engine.
    associatedtype StoredType: Sendable

    /// Loads the entries currently available from storage.
    ///
    /// A cache calls this method once, and only when ``loadMetadata()`` returns `nil`.
    ///
    /// - Returns: The entries loaded by the implementation, in any order. When several entries
    ///   have the same key, the cache keeps the last one.
    @discardableResult func load() -> [CacheEntry<KeyType, StoredType>]

    /// Removes an entry from storage.
    ///
    /// A cache can call this method for an entry that was never persisted, such as one evicted as
    /// it was added. Do nothing when storage holds no entry for the key.
    ///
    /// - Parameter entry: The entry whose stored representation should be removed.
    func delete(_ entry: CacheEntry<KeyType, StoredType>)

    /// Persists an entry to storage, replacing any earlier entry for the same key.
    ///
    /// A cache calls this method for each added entry it keeps. With the LRU policy, it also calls
    /// it after reads whose access date ``persistMetadata(_:)`` didn't persist. When the call fails, leave the earlier
    /// entry for the key intact, since after a read it still holds the current value.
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
    ///   values only through ``load()``. When several have the same key, the cache keeps the last
    ///   one. The default implementation returns `nil`.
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
    ///   The default implementation returns `nil`, and stops the process if ``loadMetadata()``
    ///   returns metadata, since every value would be lost.
    func loadValue(for key: KeyType) -> StoredType?

    /// Removes the entry for a key from storage.
    ///
    /// A cache calls this method instead of ``delete(_:)`` to remove an entry whose value
    /// it hasn't loaded, which happens only when ``loadMetadata()`` returns a non-`nil` value,
    /// when ``persist(_:)`` fails for an added entry, and when removing a key it holds no entry for.
    /// Storage may hold no entry for the key; do nothing then.
    ///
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

    /// Returns `nil`, or stops the process if the engine returns metadata without loading values.
    func loadValue(for _: KeyType) -> StoredType? {
        precondition(
            loadMetadata() == nil,
            "\(Self.self) returns entry metadata from loadMetadata(), so it must also implement loadValue(for:) -> \(StoredType.self)?"
        )
        return nil
    }

    /// Returns `false`, so caches persist whole entries.
    func persistMetadata(_: CacheEntryMetadata<KeyType>) -> Bool {
        false
    }
}
