import Foundation
@testable import SwiftStashNetworkTime
import Testing

#if canImport(Kronos)

    struct NetworkTimeClockTests {

        @Test func `uses the system date until synchronized`() {
            let clock = NetworkTimeClock()

            #expect(abs(clock.now.timeIntervalSinceNow) < 1)
        }

        @Test func `advances from the synchronized date`() async throws {
            let clock = NetworkTimeClock()
            let synchronized = Date(timeIntervalSince1970: 1000)

            clock.record(synchronized)
            let first = clock.now
            try await Task.sleep(for: .milliseconds(10))
            let second = clock.now

            #expect(first >= synchronized)
            #expect(first.timeIntervalSince(synchronized) < 1)
            #expect(second > first)
        }

        @Test func `a reading earlier than the synchronization does not move the clock back`() {
            let clock = NetworkTimeClock()
            let synchronized = Date(timeIntervalSince1970: 1000)

            clock.record(synchronized, at: .max)

            #expect(clock.now == synchronized)
        }

        @Test func `reads while synchronizing concurrently`() async {
            let clock = NetworkTimeClock()

            await withTaskGroup(of: Void.self) { group in
                for index in 0 ..< 8 {
                    group.addTask {
                        for iteration in 0 ..< 1000 {
                            if index == 0 {
                                clock.record(Date(timeIntervalSince1970: Double(iteration)))
                            } else {
                                _ = clock.now
                            }
                        }
                    }
                }
            }

            #expect(clock.now.timeIntervalSince1970 < 1000)
        }
    }

    /// Synchronizing clocks, which share the time that Kronos stores for the process.
    ///
    /// They synchronize with a loopback address that this device doesn't use. Nothing there responds or
    /// refuses the requests, so a synchronization lasts until its requests time out after many seconds.
    @Suite(.serialized) @MainActor struct NetworkTimeSynchronizationTests {
        private static let storageKey = "KronosStableTime"

        /// How far ahead of the system date the stored network time is.
        private let offset: TimeInterval = 1_000_000

        /// Stores a network time as an earlier synchronization in this boot session does.
        private func storeSynchronizedTime() {
            var request = [CTL_KERN, KERN_BOOTTIME]
            var bootTime = timeval()
            var size = MemoryLayout<timeval>.stride
            #expect(sysctl(&request, 2, &bootTime, &size, nil, 0) == 0)
            let now = Date().timeIntervalSince1970
            let boot = Double(bootTime.tv_sec) + Double(bootTime.tv_usec) / 1_000_000
            UserDefaults.standard.set(["Uptime": now - boot, "Timestamp": now, "Offset": offset], forKey: Self.storageKey)
        }

        private func usesStoredTime(_ clock: NetworkTimeClock) -> Bool {
            abs(clock.now.timeIntervalSinceNow - offset) < 5
        }

        @Test func `a restored time applies as soon as synchronizing on the main thread returns`() {
            defer { UserDefaults.standard.removeObject(forKey: Self.storageKey) }
            storeSynchronizedTime()
            let clock = NetworkTimeClock()

            clock.synchronize(from: "127.0.0.2")

            #expect(usesStoredTime(clock))
        }

        @Test func `a restored time applies when synchronizing on another thread`() async throws {
            defer { UserDefaults.standard.removeObject(forKey: Self.storageKey) }
            storeSynchronizedTime()
            let clock = NetworkTimeClock()

            await Task.detached { clock.synchronize(from: "127.0.0.2") }.value
            for _ in 0 ..< 500 where !usesStoredTime(clock) {
                try await Task.sleep(for: .milliseconds(10))
            }

            #expect(usesStoredTime(clock))
        }

        @Test func `a time learned after the first sample is lost applies before synchronization ends`() async throws {
            defer { UserDefaults.standard.removeObject(forKey: Self.storageKey) }
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
            let clock = NetworkTimeClock()
            clock.synchronize(from: "127.0.0.2")
            #expect(abs(clock.now.timeIntervalSinceNow) < 1)

            // Another clock's synchronization stands in for a later sample, which sets the same shared time.
            storeSynchronizedTime()
            NetworkTimeClock().synchronize(from: "127.0.0.2")
            for _ in 0 ..< 300 where !usesStoredTime(clock) {
                try await Task.sleep(for: .milliseconds(10))
            }

            #expect(usesStoredTime(clock))
        }
    }

#endif

struct SharedNetworkTimeClockTests {

    @Test func `shared clock follows real time`() async throws {
        let before = NetworkTimeClock.shared.now
        try await Task.sleep(for: .milliseconds(10))
        #expect(NetworkTimeClock.shared.now > before)
    }
}
