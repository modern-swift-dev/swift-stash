import Foundation

/// A source of the current date for a ``Cache``.
///
/// The cache uses its clock to timestamp new entries and accesses, and to decide
/// which entries have expired. Caches use ``SystemClock`` unless you pass another clock:
/// `NetworkTimeClock`, from the `SwiftStashNetworkTime` library, for time that doesn't depend
/// on the device's date setting once it's synchronized, or ``ManualClock`` in tests.
///
/// A clock's time can move back, as when someone corrects a device date that was set ahead:
/// - When it moves back by a minute or less, the cache keeps its entries, and dates new entries and
///   accesses just after its latest one until the clock catches up.
/// - When it moves back further, the cache removes the entries created, or with the LRU policy last
///   accessed, more than a minute after the clock's new time. They count as expired, because they
///   would otherwise outlive their lifetimes.
public protocol CacheClock: Sendable {

    /// The current date.
    var now: Date { get }
}

/// A clock that reads the system date.
///
/// This is the default clock of a ``Cache``. It is a wall clock, so its time moves when the
/// system date changes, including when the user changes the device's date setting.
public struct SystemClock: CacheClock {

    /// Creates a system clock.
    public init() {}

    /// The current system date.
    public var now: Date {
        Date()
    }
}

/// A clock whose date changes only when you set or advance it.
///
/// Pass a manual clock to a ``Cache`` to test expiration and eviction without waiting
/// for real time to pass. Each instance is independent, so tests using separate
/// clocks can run in parallel.
///
/// Example:
/// ```swift
/// let clock = ManualClock()
/// let cache = Cache(policy: .fifo(threshold: 60), storageEngine: storage, clock: clock)
/// await cache.add("value", for: "key")
/// clock.advance(by: 60)
/// await cache.evictExpired()
/// ```
public final class ManualClock: CacheClock, @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date

    /// Creates a clock set to a date.
    ///
    /// - Parameter now: The clock's initial date. The default is the current system date.
    public init(now: Date = Date()) {
        date = now
    }

    /// The clock's current date.
    public var now: Date {
        lock.withLock { date }
    }

    /// Moves the clock by a time interval.
    ///
    /// - Parameter interval: The number of seconds to move. A negative value moves the clock backward.
    public func advance(by interval: TimeInterval) {
        lock.withLock { date.addTimeInterval(interval) }
    }

    /// Sets the clock to a date.
    ///
    /// - Parameter newDate: The clock's new date.
    public func set(_ newDate: Date) {
        lock.withLock { date = newDate }
    }
}
