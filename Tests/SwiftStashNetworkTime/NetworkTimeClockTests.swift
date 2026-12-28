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

#endif

struct SharedNetworkTimeClockTests {

    @Test func `shared clock follows real time`() async throws {
        let before = NetworkTimeClock.shared.now
        try await Task.sleep(for: .milliseconds(10))
        #expect(NetworkTimeClock.shared.now > before)
    }
}
