import Foundation
public import SwiftStash

#if canImport(Kronos)
    private import Kronos
#endif

/// A shared wall clock that uses NTP time when available.
///
/// Pass this clock to a `Cache` so expiration doesn't depend on the device's date setting.
/// On platforms where Kronos is available,
/// the clock returns its synchronized time after synchronization succeeds and
/// otherwise falls back to the system date. It is a wall clock, so its time can
/// move backward when the system date or the synchronized time changes.
///
/// To control time in tests, pass a `ManualClock` to the cache instead.
public final class NetworkTimeClock: CacheClock, @unchecked Sendable {
    // Unchecked: `reference` is only accessed while holding `lock`.

    /// The process-wide network time clock.
    public static let shared = NetworkTimeClock()

    private let lock = NSLock()

    /// The latest synchronized date and the monotonic time when it was read.
    ///
    /// Kronos updates its time on the main thread without synchronization, so the clock reads
    /// Kronos only there and advances this date by the monotonic time elapsed since.
    private var reference: (date: Date, uptime: UInt64)?

    init() {}

    /// The synchronized NTP date, or the current system date.
    public var now: Date {
        #if canImport(Kronos)
            guard let reference = lock.withLock({ reference }) else {
                return Date()
            }
            let uptime = Self.uptime()
            let elapsed = uptime > reference.uptime ? uptime - reference.uptime : 0
            return reference.date.addingTimeInterval(Double(elapsed) / 1_000_000_000)
        #else
            return Date()
        #endif
    }

    /// Starts NTP synchronization.
    ///
    /// The clock uses the system date until you call this method and synchronization
    /// succeeds. Call it once early in your app's lifetime. Synchronization queries NTP
    /// servers from the main run loop and returns immediately.
    ///
    /// This method has no effect on platforms where Kronos isn't available (watchOS,
    /// visionOS, and Linux).
    public func synchronize() {
        #if canImport(Kronos)
            DispatchQueue.main.async {
                Clock.sync(
                    first: { date, _ in self.record(date) },
                    completion: { date, _ in
                        if let date {
                            self.record(date)
                        }
                    }
                )
                // A time synchronized earlier in this boot session, restored by Kronos.
                if let date = Clock.now {
                    self.record(date)
                }
            }
        #endif
    }

    #if canImport(Kronos)
        /// Makes a synchronized date the clock's date at a monotonic time, by default the current one.
        func record(_ date: Date, at uptime: UInt64 = uptime()) {
            lock.withLock { reference = (date, uptime) }
        }

        /// Nanoseconds of a monotonic clock that keeps counting while the device sleeps.
        ///
        /// `CLOCK_MONOTONIC` is derived from the system date and the boot time, which aren't updated
        /// at the same instant, so it can be off while someone changes the date.
        private static func uptime() -> UInt64 {
            clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        }
    #endif
}
