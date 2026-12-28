import Foundation

/// The order used to evict entries from a ``Cache``, and the age at which entries expire.
///
/// Pass `.infinity` as the threshold for entries that never expire by age, such as in a cache
/// limited only by its maximum count or cost. Entries added with their own lifetime still expire.
/// Creating a cache with a threshold that isn't a number stops the process.
public enum EvictionPolicy: Sendable, Equatable {

    /// Evicts entries in first-in, first-out order.
    ///
    /// - Parameter threshold: The maximum age, in seconds, before an entry is considered expired.
    case fifo(threshold: TimeInterval)

    /// Evicts entries in last-in, first-out order.
    ///
    /// - Parameter threshold: The maximum age, in seconds, before an entry is considered expired.
    case lifo(threshold: TimeInterval)

    /// Evicts entries in least-recently-used order.
    ///
    /// - Parameter threshold: The maximum interval, in seconds, since an entry was last accessed before it is considered expired.
    case lru(threshold: TimeInterval)

    /// The age at which entries expire, in seconds.
    var threshold: TimeInterval {
        switch self {
            case let .fifo(threshold),
                 let .lifo(threshold),
                 let .lru(threshold):
                threshold
        }
    }
}

/// An actor-isolated cache backed by a storage engine.
///
/// The cache loads entries from its storage engine when it's first used, and persists additions
/// and removals through that engine. With the LRU policy, it also persists the access dates of reads,
/// at most once per entry every 1% of the policy's threshold, up to once a minute.
/// When the engine supports it, values are read from storage the first time they're needed and then
/// kept in memory until ``unloadValues()`` releases them. Use an ``EvictionPolicy`` to choose the
/// order used when reducing the cache to a maximum number of entries.
///
/// Example usage:
/// ```swift
/// let cache = Cache(
///     policy: .lru(threshold: 300),
///     storageEngine: MemoryStorageEngine<String, String>()
/// )
/// await cache.add("value", for: "key")
/// let value = await cache["key"]
/// ```
public actor Cache<StorageEngineType: StorageEngine> {

    /// The type used to identify entries in this cache.
    public typealias KeyType = StorageEngineType.KeyType

    /// The type of values stored in this cache.
    public typealias CacheType = StorageEngineType.StoredType

    /// The order used to evict entries from the cache.
    public typealias EvictionPolicy = SwiftStash.EvictionPolicy

    /// A Boolean value indicating whether the cache contains no entries.
    ///
    /// Like ``count`` and ``keys()``, it takes into account expired entries that haven't been read
    /// or evicted yet.
    public var isEmpty: Bool {
        loadIfNeeded()
        return slots.isEmpty
    }

    /// The number of entries currently held by the cache.
    ///
    /// The count includes expired entries that haven't been read or evicted yet.
    public var count: Int {
        loadIfNeeded()
        return slots.count
    }

    /// The total cost of the entries currently held by the cache, or `0` when the cache has no cost limit.
    public var totalCost: Int {
        loadIfNeeded()
        return loadedTotalCost.clamped
    }

    /// The executor that runs the cache's work, including its storage engine's I/O, on a serial queue
    nonisolated let executor = CacheExecutor(label: "SwiftStash.Cache")

    /// The executor that runs the cache's work.
    ///
    /// Each cache runs on its own serial dispatch queue, so blocking storage I/O doesn't occupy
    /// a thread of Swift's cooperative thread pool.
    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        executor.asUnownedSerialExecutor()
    }

    /// The total cost of the entries in `slots`
    private var loadedTotalCost = TotalCost()

    /// Whether the entries have been loaded from the storage engine
    private var hasLoaded = false

    /// The Storage Policy
    private let storageEngine: StorageEngineType

    /// The Eviction Policy
    private let policy: EvictionPolicy

    /// The clock used to timestamp entries and find expired ones
    private let clock: any CacheClock

    /// The latest date the cache has used, which is never earlier than the dates of its entries
    private var latestDate = Date.distantPast

    /// The maximum number of entries kept after each addition, if any
    private let maxCount: Int?

    /// The maximum total cost kept after each addition, if any
    private let costLimit: CostLimit<CacheType>?

    /// Whether the storage engine loads values on demand, so values can be released from memory
    private var loadsValuesLazily = false

    /// The entries, each with its value once loaded
    private var slots: [KeyType: Slot] = [:]

    /// The fetches in progress for ``value(for:expiresAfter:orFetch:)``, by key
    private var fetches: [KeyType: Fetch] = [:]

    #if canImport(Darwin)
        /// Releases loaded values when the system reports memory pressure, once the cache knows
        /// its storage engine can load them again
        private var memoryPressureSource: any DispatchSourceMemoryPressure?
    #endif

    /// A fetch in progress, and the lifetime its value gets
    private struct Fetch {
        let task: Task<CacheType, any Error>
        let lifetime: TimeInterval?
    }

    /// An entry's metadata, and its value once loaded from storage
    private struct Slot {
        var metadata: CacheEntryMetadata<KeyType>
        var value: CacheType?

        /// The last-access date most recently persisted or loaded
        var persistedAccess: Date

        /// Whether the storage engine holds the value. A value it failed to persist exists only
        /// in memory, so it must not be unloaded.
        var isPersisted: Bool

        init(metadata: CacheEntryMetadata<KeyType>, value: CacheType?, isPersisted: Bool) {
            self.metadata = metadata
            self.value = value
            self.isPersisted = isPersisted
            persistedAccess = metadata.lastAccess
        }
    }

    /// Creates a cache that loads the entries provided by its storage engine.
    ///
    /// The cache loads entries from its storage engine on its own queue when it's first used, so
    /// creating a cache doesn't perform I/O. When the storage engine supports it, as
    /// ``DiskStorageEngine`` does, the cache loads only the entries' metadata and reads each
    /// value from storage the first time it's needed.
    ///
    /// - Parameters:
    ///   - policy: The policy used by ``evictExpired()`` and ``evictUntil(maxCount:)``. Defaults to LRU with a 300-second threshold.
    ///   - storageEngine: The storage engine that loads and persists cache entries.
    ///   - clock: The clock used to timestamp entries and find expired ones. Defaults to ``SystemClock``.
    ///     See ``CacheClock`` for what happens when its time moves back.
    ///   - maxCount: The maximum number of entries to keep. When an addition leaves the cache with
    ///     more entries, it calls ``evictUntil(maxCount:)`` with this value. Pass `nil`, the default,
    ///     to keep any number of entries. Entries loaded from storage aren't evicted until the next addition.
    ///   - costLimit: The maximum total cost of the entries, and how to compute each value's cost.
    ///     When an addition takes the total cost over the limit, the cache removes expired entries
    ///     and then evicts entries in policy order until the total is within it. A value that costs more than the limit
    ///     by itself isn't kept, and doesn't evict other entries. Pass `nil`, the default, for no limit.
    ///     Entries loaded from storage aren't evicted until the next addition. Entries whose values
    ///     haven't been loaded count with the cost recorded when they were stored; values stored
    ///     by a cache without a cost limit are loaded with the entries to compute their cost, which
    ///     is then stored for later. See ``CostLimit`` before you change how costs are computed.
    public init(
        policy: EvictionPolicy = .lru(threshold: 300),
        storageEngine: StorageEngineType,
        clock: any CacheClock = SystemClock(),
        maxCount: Int? = nil,
        costLimit: CostLimit<CacheType>? = nil
    ) {
        precondition(!policy.threshold.isNaN, "The eviction policy's threshold must be a number")
        self.policy = policy
        self.clock = clock
        self.maxCount = maxCount
        self.costLimit = costLimit
        self.storageEngine = storageEngine
    }

    /// Loads the entries from the storage engine the first time the cache is used.
    private func loadIfNeeded() {
        guard !hasLoaded else {
            return
        }
        hasLoaded = true
        var loaded: [KeyType: Slot] = [:]
        if let metadata = storageEngine.loadMetadata() {
            loadsValuesLazily = true
            observeMemoryPressure()
            for var entry in metadata {
                var value: CacheType?
                if let costLimit, entry.cost == nil {
                    // Stored without a cost limit, so the value is needed to compute its cost.
                    guard let loadedValue = storageEngine.loadValue(for: entry.key) else {
                        continue
                    }
                    value = loadedValue
                    entry.cost = costLimit.cost(of: loadedValue)
                    // When this fails, the next cache computes the cost again.
                    storageEngine.persistMetadata(entry)
                } else if costLimit == nil {
                    entry.cost = nil
                } else if let cost = entry.cost, cost < 0 {
                    entry.cost = 0
                }
                loaded[entry.key] = Slot(metadata: entry, value: value, isPersisted: true)
            }
        } else {
            loadsValuesLazily = false
            for entry in storageEngine.load() {
                var metadata = entry.metadata
                metadata.cost = costLimit?.cost(of: entry.value)
                loaded[entry.key] = Slot(metadata: metadata, value: entry.value, isPersisted: true)
            }
        }
        slots = loaded
        for slot in loaded.values {
            loadedTotalCost += slot.metadata.cost ?? 0
        }
        latestDate = loaded.values.reduce(.distantPast) { max($0, newestDate(of: $1.metadata)) }
    }

    /// How far the clock can move back without the cache dropping the entries dated ahead of it,
    /// so small corrections, as when network time synchronizes, keep fresh entries.
    private static var clockTolerance: TimeInterval { 60 }

    /// Advances the cache's date to the clock's, and returns the date for the current operation.
    ///
    /// When the clock moves back by up to ``clockTolerance``, the date keeps increasing slightly
    /// until the clock catches up, so new entries and reads still rank after earlier ones. When it moves
    /// back further, the entries dated beyond the tolerance are removed, since they would outlive
    /// their lifetimes and be preferred to every new entry.
    private func advanceDate() -> Date {
        let now = clock.now
        guard now < latestDate else {
            latestDate = now
            return now
        }
        let latestAllowed = now.addingTimeInterval(Self.clockTolerance)
        if latestDate > latestAllowed {
            latestDate = now
            for metadata in slots.values.map(\.metadata) {
                let date = newestDate(of: metadata)
                if date > latestAllowed {
                    remove(metadata.key)
                } else {
                    latestDate = max(latestDate, date)
                }
            }
        }
        if latestDate > now {
            // Dates have a resolution of about a quarter of a microsecond on disk.
            latestDate = min(latestDate.addingTimeInterval(0.000_001), latestAllowed)
        }
        return latestDate
    }

    /// The latest of an entry's dates that the eviction policy or the entry's lifetime depends on.
    private func newestDate(of metadata: CacheEntryMetadata<KeyType>) -> Date {
        max(metadata.creation, orderingDate(of: metadata))
    }

    /// The date the eviction policy orders an entry by.
    private func orderingDate(of metadata: CacheEntryMetadata<KeyType>) -> Date {
        switch policy {
            case .fifo,
                 .lifo:
                metadata.creation
            case .lru:
                metadata.lastAccess
        }
    }

    /// Calls ``unloadValues()`` whenever the system reports memory pressure, on Apple platforms.
    private func observeMemoryPressure() {
        #if canImport(Darwin)
            let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: executor.queue)
            // The handler holds the cache as a non-generic existential, so it doesn't capture the
            // storage engine's type, whose conformance could be isolated.
            let cache: any ValueUnloading = self
            source.setEventHandler { @Sendable [weak cache] in
                guard let cache else {
                    return
                }
                Task { await cache.unloadValues() }
            }
            source.resume()
            memoryPressureSource = source
        #endif
    }

    deinit {
        #if canImport(Darwin)
            memoryPressureSource?.cancel()
        #endif
    }

    #if canImport(Darwin)
        /// Whether the cache releases its loaded values when the system reports memory pressure
        var observesMemoryPressure: Bool {
            memoryPressureSource != nil
        }
    #endif

    /// Returns all keys currently held by the cache.
    ///
    /// The keys include expired entries that haven't been read or evicted yet.
    ///
    /// - Returns: An unordered array of cache keys.
    public func keys() -> [KeyType] {
        loadIfNeeded()
        // Replacing an entry keeps the dictionary's own key, which can be spelled differently.
        return slots.values.map(\.metadata.key)
    }

    /// Returns all unexpired values held by the cache.
    ///
    /// Listing values doesn't record an access to each entry, so it doesn't change LRU
    /// eviction order or extend LRU lifetimes. Expired entries are removed instead of returned.
    /// Values that haven't been loaded yet are read from storage; entries whose values can't
    /// be read are removed.
    ///
    /// - Returns: An unordered array of cached values.
    public func values() -> [CacheType] {
        loadIfNeeded()
        evictExpired()
        return Array(slots.keys).compactMap { loadedValue(for: $0) }
    }

    /// Returns the entry for a key and records an access when it exists.
    ///
    /// An expired entry is removed instead of returned.
    ///
    /// - Parameter key: The key identifying the entry.
    /// - Returns: The matching cache entry, or `nil` when the key is not present or the entry has expired.
    public func entry(for key: KeyType) -> CacheEntry<KeyType, CacheType>? {
        loadIfNeeded()
        return access(key, at: advanceDate())
    }

    /// Returns whether the cache holds an unexpired entry for a key.
    ///
    /// Unlike reading the value, this method doesn't record an access, so it doesn't
    /// affect LRU eviction order, and it doesn't load the value from storage.
    ///
    /// - Parameter key: The key identifying the entry.
    /// - Returns: `true` when the cache holds an unexpired entry for `key`; otherwise, `false`.
    public func contains(_ key: KeyType) -> Bool {
        loadIfNeeded()
        let now = advanceDate()
        guard let slot = slots[key] else {
            return false
        }
        return !isExpired(slot.metadata, at: now)
    }

    /// Releases the values held in memory that the storage engine can load again on demand.
    ///
    /// Entries stay in the cache, and their values are read from storage the next time they're
    /// needed. Call this method to reduce memory use. On Apple platforms, the cache also calls it
    /// whenever the system reports memory pressure. Values the storage engine failed to persist,
    /// when they were added or last read, stay in memory. The method has no effect when the storage engine can't load values on
    /// demand, as with ``MemoryStorageEngine``.
    public func unloadValues() {
        loadIfNeeded()
        guard loadsValuesLazily else {
            return
        }
        for (key, slot) in slots where slot.isPersisted {
            slots[key]?.value = nil
        }
    }

    /// Records an access to an unexpired entry, or removes the entry if it has expired.
    ///
    /// Only the LRU policy depends on access dates, so other policies don't persist accesses.
    /// The LRU policy persists an access only once the persisted access date is older than
    /// ``accessPersistenceInterval(for:)``, so frequent reads of an entry don't each write to storage.
    private func access(_ key: KeyType, at now: Date) -> CacheEntry<KeyType, CacheType>? {
        guard let slot = slots[key] else {
            return nil
        }
        guard !isExpired(slot.metadata, at: now) else {
            remove(key)
            return nil
        }
        guard let value = loadedValue(for: key), var metadata = slots[key]?.metadata else {
            return nil
        }
        metadata.updateLastAccess(at: now)
        slots[key]?.metadata = metadata
        let entry = CacheEntry(metadata: metadata, value: value)
        if case let .lru(threshold) = policy, let persistedAccess = slots[key]?.persistedAccess,
           now.timeIntervalSince(persistedAccess) >= Self.accessPersistenceInterval(for: threshold) {
            // Storage may still hold an older value of an unpersisted entry, so persist it whole.
            if !slot.isPersisted || !storageEngine.persistMetadata(metadata) {
                slots[key]?.isPersisted = storageEngine.persist(entry)
            }
            slots[key]?.persistedAccess = now
        }
        return entry
    }

    /// The time an LRU cache lets pass before persisting another access to an entry: 1% of the
    /// threshold, so an entry reloaded from storage expires at most that much early, and at
    /// most a minute, so reloaded entries keep their LRU order to within a minute.
    static func accessPersistenceInterval(for threshold: TimeInterval) -> TimeInterval {
        min(threshold / 100, 60)
    }

    /// Returns an entry's value, loading it from storage if needed.
    ///
    /// An entry whose value can't be loaded is removed from the cache but left to its storage
    /// engine, which removes stored entries that can't be read and keeps those that are only
    /// unavailable, such as protected files while the device is locked.
    private func loadedValue(for key: KeyType) -> CacheType? {
        guard var slot = slots[key] else {
            return nil
        }
        if let value = slot.value {
            return value
        }
        guard let value = storageEngine.loadValue(for: key) else {
            slots.removeValue(forKey: key)
            loadedTotalCost -= slot.metadata.cost ?? 0
            return nil
        }
        slot.value = value
        if let costLimit {
            let cost = costLimit.cost(of: value)
            loadedTotalCost += cost
            loadedTotalCost -= slot.metadata.cost ?? 0
            slot.metadata.cost = cost
        }
        slots[key] = slot
        return value
    }

    /// Whether an entry has reached its own expiration date or the eviction policy's threshold.
    private func isExpired(_ entry: CacheEntryMetadata<KeyType>, at now: Date) -> Bool {
        if let expiration = entry.expiration, expiration <= now {
            return true
        }
        return orderingDate(of: entry) <= Date(timeInterval: -policy.threshold, since: now)
    }

    /// Adds multiple values to the cache using their corresponding keys.
    ///
    /// All entries in the batch receive the same creation and last-access time. When the batch
    /// takes the cache over its maximum count or cost limit, some of the new entries may be evicted
    /// immediately, as described in ``add(_:for:expiresAfter:)``.
    ///
    /// - Parameters:
    ///   - values: Key-value pairs to add. An existing entry with the same key is replaced.
    ///   - lifetime: The number of seconds after which the entries expire, even if the eviction
    ///     policy's threshold hasn't been reached. Pass `nil`, the default, or `.infinity` to rely on the policy alone.
    ///     A lifetime that isn't a number stops the process.
    public func add(_ values: [(KeyType, CacheType)], expiresAfter lifetime: TimeInterval? = nil) {
        loadIfNeeded()
        let creation = advanceDate()
        let expiration = Self.expiration(after: lifetime, from: creation)
        var added: [KeyType: CacheEntry<KeyType, CacheType>] = [:]
        for value in values {
            let entry = CacheEntry(
                key: value.0,
                value: value.1,
                creation: creation,
                lastAccess: creation,
                expiration: expiration,
                cost: costLimit?.cost(of: value.1)
            )
            store(entry)
            added[entry.key] = entry
        }
        enforceLimits()
        for entry in added.values where slots[entry.key] != nil {
            persistAddition(entry)
        }
    }

    /// Adds a value to the cache for a key.
    ///
    /// An existing entry with the same key is replaced.
    ///
    /// When the addition takes the cache over its maximum count or cost limit, the cache first
    /// removes expired entries, and then evicts entries in policy order. That can include the new entry:
    /// - With LIFO, the newest entry goes first, so the new entry is evicted unless removing
    ///   expired entries was enough.
    /// - With FIFO and LRU, the new entry goes last, after every entry with an earlier date. Among
    ///   entries with the same date, the lowest key goes first.
    /// - With any policy, a value that costs more than the cost limit by itself is evicted right
    ///   away, and a maximum count of zero or less keeps no entry.
    ///
    /// - Parameters:
    ///   - value: The value to cache.
    ///   - key: The key used to retrieve the value.
    ///   - lifetime: The number of seconds after which the entry expires, even if the eviction
    ///     policy's threshold hasn't been reached. Pass `nil`, the default, or `.infinity` to rely on the policy alone.
    ///     A lifetime that isn't a number stops the process.
    /// - Returns: The cache entry created for the value, even when it was evicted immediately.
    @discardableResult public func add(
        _ value: CacheType,
        for key: KeyType,
        expiresAfter lifetime: TimeInterval? = nil
    ) -> CacheEntry<KeyType, CacheType> {
        loadIfNeeded()
        let now = advanceDate()
        let entry = CacheEntry(
            key: key,
            value: value,
            creation: now,
            lastAccess: now,
            expiration: Self.expiration(after: lifetime, from: now),
            cost: costLimit?.cost(of: value)
        )
        store(entry)
        enforceLimits()
        if slots[key] != nil {
            persistAddition(entry)
        }
        return entry
    }

    /// Returns the value for a key, fetching and adding it when the cache holds no unexpired value.
    ///
    /// Reading a cached value records an access, like the subscript. While a fetch for a key is in
    /// progress, other calls for that key wait for it instead of starting another, and receive its
    /// value or error. The value is in the cache by the time any of them resumes, unless a limit,
    /// removal, or newer addition says otherwise. A fetch that throws adds nothing, and a call made
    /// after it throws starts another.
    ///
    /// Cancelling a caller doesn't cancel the fetch, which other callers may be waiting for; the
    /// cancelled caller also waits until the fetch ends. A fetch that asks the same cache for its own
    /// key waits for itself and never finishes.
    ///
    /// Adding or removing the key, or clearing the cache, while a fetch is in progress takes
    /// precedence over the fetch: its callers still receive the fetched value, but the cache
    /// doesn't add it, and later calls don't wait for it.
    ///
    /// Example:
    /// ```swift
    /// let profile = try await cache.value(for: userID, expiresAfter: 600) {
    ///     try await api.profile(for: userID)
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - key: The key identifying the value.
    ///   - lifetime: The number of seconds after which a fetched value expires, even if the eviction
    ///     policy's threshold hasn't been reached. Pass `nil`, the default, or `.infinity` to rely on the policy alone.
    ///     A lifetime that isn't a number stops the process.
    ///     A call that waits for a fetch in progress uses the lifetime of the call that started it.
    ///   - fetch: Produces the value when the cache doesn't hold it.
    /// - Returns: The cached or fetched value.
    /// - Throws: The error thrown by `fetch`.
    public func value(
        for key: KeyType,
        expiresAfter lifetime: TimeInterval? = nil,
        orFetch fetch: @escaping @Sendable () async throws -> CacheType
    ) async throws -> CacheType {
        Self.checkLifetime(lifetime)
        if let value = self[key] {
            return value
        }
        let current = fetches[key] ?? Fetch(task: Task { try await fetch() }, lifetime: lifetime)
        fetches[key] = current
        // The callers sharing a fetch resume in any order, and the first one ends it for all.
        // Adding or removing the key during the fetch forgets the fetch, whose value is then outdated.
        defer {
            if fetches[key]?.task == current.task {
                fetches[key] = nil
            }
        }
        let value = try await current.task.value
        if fetches[key]?.task == current.task {
            add(value, for: key, expiresAfter: current.lifetime)
        }
        return value
    }

    /// Stops the process for a lifetime that isn't a number, with which an entry would never expire.
    private static func checkLifetime(_ lifetime: TimeInterval?) {
        precondition(lifetime?.isNaN != true, "An entry's lifetime must be a number")
    }

    /// The date when a lifetime ends, or `nil` for one that never does, since storage engines may
    /// not be able to persist an infinite date.
    private static func expiration(after lifetime: TimeInterval?, from date: Date) -> Date? {
        checkLifetime(lifetime)
        guard let lifetime, lifetime != .infinity else {
            return nil
        }
        return date.addingTimeInterval(lifetime)
    }

    /// Inserts or replaces an entry, keeping the total cost up to date.
    private func store(_ entry: CacheEntry<KeyType, CacheType>) {
        fetches[entry.key] = nil
        loadedTotalCost += entry.cost ?? 0
        loadedTotalCost -= slots[entry.key]?.metadata.cost ?? 0
        slots[entry.key] = Slot(metadata: entry.metadata, value: entry.value, isPersisted: false)
    }

    /// Persists an added entry. When that fails, the entry stays in memory only, and any older
    /// entry stored for its key is deleted so it can't be loaded in place of the newer value.
    private func persistAddition(_ entry: CacheEntry<KeyType, CacheType>) {
        if storageEngine.persist(entry) {
            slots[entry.key]?.isPersisted = true
        } else {
            storageEngine.delete(forKey: entry.key)
        }
    }

    /// Evicts entries when the cache exceeds its maximum count or cost.
    ///
    /// Additions call this method before persisting their entries, so entries it evicts
    /// right away are never written to storage.
    ///
    /// Entries that cost more than the limit by themselves go first, since evicting the others
    /// can't make room for them.
    private func enforceLimits() {
        if let costLimit, loadedTotalCost.clamped > costLimit.maxCost {
            for slot in slots.values where (slot.metadata.cost ?? 0) > costLimit.maxCost {
                remove(slot.metadata.key)
            }
        }
        if let maxCount, slots.count > maxCount {
            if maxCount > 0 {
                evictUntil(maxCount: maxCount)
            } else {
                // Clearing the cache would also forget the fetches in progress for other keys.
                slots.keys.forEach(remove)
            }
        }
        if let costLimit, loadedTotalCost.clamped > costLimit.maxCost {
            evictExpired()
            evict { loadedTotalCost.clamped > costLimit.maxCost }
        }
    }

    /// Removes the entry for a key from the cache and its storage engine.
    ///
    /// The storage engine removes its entry even when the cache doesn't hold one, such as after
    /// a read forgot an entry whose file couldn't be opened while the device was locked.
    ///
    /// - Parameter key: The key of the entry to remove.
    public func remove(_ key: KeyType) {
        loadIfNeeded()
        fetches[key] = nil
        guard let slot = slots.removeValue(forKey: key) else {
            storageEngine.delete(forKey: key)
            return
        }
        loadedTotalCost -= slot.metadata.cost ?? 0
        if let value = slot.value {
            storageEngine.delete(CacheEntry(metadata: slot.metadata, value: value))
        } else {
            storageEngine.delete(forKey: key)
        }
    }

    /// Accesses the value associated with a key.
    ///
    /// Reading an existing value updates its last-access date. With the LRU policy, the updated
    /// metadata is also persisted, so the access survives a reload, unless the entry's access
    /// was persisted less than 1% of the threshold ago, or less than a minute ago with
    /// thresholds over 100 minutes.
    /// Reading an expired value removes its entry and returns `nil`.
    /// To add or remove values, use ``add(_:for:expiresAfter:)`` and ``remove(_:)``.
    ///
    /// - Parameter key: The key of the entry to access.
    /// - Returns: The cached value, or `nil` if the key is not present.
    public subscript(key: KeyType) -> CacheType? {
        loadIfNeeded()
        return access(key, at: advanceDate())?.value
    }

    /// Removes all entries from the cache and clears its storage engine.
    public func clear() {
        loadIfNeeded()
        fetches.removeAll()
        slots.removeAll()
        loadedTotalCost = TotalCost()
        storageEngine.clear()
    }

    /// Removes entries that have reached their expiration date or whose age meets or exceeds
    /// the eviction policy's threshold.
    ///
    /// FIFO and LIFO policies compare the creation date; LRU compares the last-access date.
    public func evictExpired() {
        loadIfNeeded()
        let now = advanceDate()
        let expiredKeys = slots.values.compactMap { isExpired($0.metadata, at: now) ? $0.metadata.key : nil }
        for key in expiredKeys {
            remove(key)
        }
    }

    /// Removes expired entries, then evicts entries until the cache contains at most a given number of items.
    ///
    /// A nonpositive maximum clears the cache. When further eviction is needed, the configured
    /// policy determines which entries are removed first. Entries with equal dates, such as
    /// those added together in one batch, are ordered by their keys' string values:
    /// FIFO and LRU remove the lowest keys first, and LIFO removes the highest keys first.
    ///
    /// - Parameter maxCount: The maximum number of entries to retain.
    /// - Returns: The number of entries remaining in the cache.
    @discardableResult public func evictUntil(maxCount: Int) -> Int {
        loadIfNeeded()

        // if specified max size is 0, then clear it
        guard maxCount > 0 else {
            clear()
            return 0
        }

        // Start by flushing old entries
        evictExpired()

        // if the number of entries is still over, when we need to delete more entries
        guard slots.count > maxCount else {
            return slots.count
        }

        // Evict according to the eviction policy
        evict { slots.count > maxCount }

        return slots.count
    }

    /// Removes entries in the order the eviction policy removes them while a condition holds.
    ///
    /// The first entry is found in a single pass, and the others are ordered only when more than
    /// one is removed, and only as far as needed, so evicting a few entries takes linear time.
    private func evict(while shouldEvict: () -> Bool) {
        guard shouldEvict(), let first = slots.values.lazy.map(rankedKey).min(by: evictsFirst) else {
            return
        }
        remove(first.key)
        guard shouldEvict() else {
            return
        }
        slots.values.map(rankedKey).visitInOrder(by: evictsFirst) { ranked in
            guard shouldEvict() else {
                return false
            }
            remove(ranked.key)
            return true
        }
    }

    /// An entry's key with the date the eviction policy orders it by and the key's string value,
    /// which orders entries with equal dates so the order doesn't depend on dictionary iteration order.
    private func rankedKey(_ slot: Slot) -> (key: KeyType, date: Date, name: String) {
        (slot.metadata.key, orderingDate(of: slot.metadata), slot.metadata.key.stringValue)
    }

    /// Whether the eviction policy removes one entry before another: FIFO and LRU remove the
    /// earliest dates and lowest keys first, and LIFO the latest dates and highest keys.
    private func evictsFirst(
        _ lhs: (key: KeyType, date: Date, name: String),
        _ rhs: (key: KeyType, date: Date, name: String)
    ) -> Bool {
        if case .lifo = policy {
            return (lhs.date, lhs.name) > (rhs.date, rhs.name)
        }
        return (lhs.date, lhs.name) < (rhs.date, rhs.name)
    }
}

/// A cache that can release its loaded values, without its generic parameters.
protocol ValueUnloading: Actor {
    func unloadValues()
}

extension Cache: ValueUnloading {}

// MARK: - Extension for identifiable types
/// Convenience APIs for cache values whose identifiers match the cache key type.
public extension Cache where CacheType: Identifiable, CacheType.ID == KeyType {
    /// Adds an identifiable value using its identifier as the cache key.
    ///
    /// - Parameters:
    ///   - value: The value to cache.
    ///   - lifetime: The number of seconds after which the entry expires, even if the eviction
    ///     policy's threshold hasn't been reached. Pass `nil`, the default, or `.infinity` to rely on the policy alone.
    ///     A lifetime that isn't a number stops the process.
    /// - Returns: The cache entry created for the value.
    @discardableResult func add(_ value: CacheType, expiresAfter lifetime: TimeInterval? = nil) -> CacheEntry<KeyType, CacheType> {
        add(value, for: value.id, expiresAfter: lifetime)
    }
}
