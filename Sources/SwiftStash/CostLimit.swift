/// A limit on the total cost of the entries in a ``Cache``.
///
/// The cache computes each value's cost when the value is added and keeps the sum of
/// all costs at or below ``maxCost`` after each addition, evicting entries in the order of its
/// eviction policy. It doesn't keep a value that costs more than ``maxCost`` by itself.
///
/// The cache also computes a value's cost when it reads the value from storage. If the cost
/// function has changed since the value was stored, that read can take the total cost over
/// ``maxCost``. The total stays over the limit until the next addition.
///
/// When you change the cost function, use a new storage directory or call ``Cache/clear()``. Stored
/// entries keep the costs of the old function until their values are read. After a change from
/// bytes to kilobytes, for example, with a limit lowered to match, every stored entry would seem to
/// exceed the limit, and the first addition would remove them all.
///
/// Example:
/// ```swift
/// let cache = Cache(
///     storageEngine: MemoryStorageEngine<String, Data>(),
///     costLimit: CostLimit(maxCost: 10_000_000) { $0.count }
/// )
/// ```
public struct CostLimit<Value>: Sendable {

    /// The maximum total cost of the cache's entries.
    public let maxCost: Int

    /// Returns the cost of a value, such as its size in bytes. Negative costs count as zero.
    public let cost: @Sendable (Value) -> Int

    /// Creates a cost limit.
    ///
    /// - Parameters:
    ///   - maxCost: The maximum total cost of the cache's entries.
    ///   - cost: Returns the cost of a value, such as its size in bytes. Negative costs count as zero.
    public init(maxCost: Int, cost: @escaping @Sendable (Value) -> Int) {
        self.maxCost = maxCost
        self.cost = cost
    }

    /// The cost of a value, clamped to zero.
    func cost(of value: Value) -> Int {
        max(0, cost(value))
    }
}
