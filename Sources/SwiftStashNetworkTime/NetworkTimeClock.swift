import Foundation
public import SwiftStash

#if canImport(Kronos)
    private import Kronos
#endif

/// A shared wall clock that uses NTP time when available.
///
/// Pass this clock to a `Cache` so expiration doesn't depend on the device's date setting once
/// the clock is synchronized. On platforms where Kronos is available,
/// the clock returns its synchronized time after synchronization succeeds and
/// otherwise falls back to the system date. It is a wall clock, so its time can
/// move backward when the system date or the synchronized time changes.
///
/// A cache used before the first synchronization follows the device's date. If that date is wrong,
/// the cache can delete valid entries as expired, or date new entries wrongly.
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
    /// succeeds. Call it once early in your app's lifetime, before you use a cache with this clock.
    /// Synchronization queries NTP servers from the main run loop and returns immediately.
    ///
    /// When an earlier synchronization succeeded since the device started, and the device's date
    /// hasn't been changed since, the clock uses its time
    /// right away: as soon as this method returns if you call it on the main thread, and otherwise once the main
    /// thread has run. A new time applies within about a second of the first response from a server.
    ///
    /// This method has no effect on platforms where Kronos isn't available (watchOS,
    /// visionOS, and Linux).
    public func synchronize() {
        #if canImport(Kronos)
            synchronize(from: "time.apple.com")
        #endif
    }

    #if canImport(Kronos)
        /// Starts synchronization with the NTP servers a host name resolves to.
        func synchronize(from pool: String) {
            // Kronos isn't thread-safe and uses the main run loop.
            guard Thread.isMainThread else {
                DispatchQueue.main.async { self.synchronize(from: pool) }
                return
            }
            // Kronos reports only the first sample and the end of the synchronization, many seconds
            // later. When the first sample is lost, this timer finds the time from the next one.
            let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                self.recordKronosTime()
            }
            Clock.sync(
                from: pool,
                first: { _, _ in self.recordKronosTime() },
                completion: { _, _ in
                    timer.invalidate()
                    self.recordKronosTime()
                }
            )
            // A time synchronized earlier in this boot session, restored by Kronos.
            recordKronosTime()
        }

        /// Makes the time Kronos knows, if any, the clock's current date. Call it on the main thread.
        private func recordKronosTime() {
            if let date = Clock.now {
                record(date)
            }
        }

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
