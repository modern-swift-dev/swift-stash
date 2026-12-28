@testable import SwiftStash
import Testing

/// Visiting elements in order, which the cache uses to evict as few or as many entries as it needs.
struct OrderedVisitTests {

    /// Numbers in an order that looks random but is the same in every run, some of them equal.
    private static func numbers(_ count: Int) -> [Int] {
        var state: UInt64 = 42
        return (0 ..< count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % max(1, count / 2)
        }
    }

    /// Visits a number of elements, and returns them with the number of comparisons it took.
    private func visit(_ limit: Int, of numbers: [Int]) -> (visited: [Int], comparisons: Int) {
        var visited: [Int] = []
        var comparisons = 0
        func isOrdered(_ lhs: Int, _ rhs: Int) -> Bool {
            comparisons += 1
            return lhs < rhs
        }
        numbers.visitInOrder(by: isOrdered) { number in
            guard visited.count < limit else {
                return false
            }
            visited.append(number)
            return true
        }
        return (visited, comparisons)
    }

    @Test(arguments: [0, 1, 2, 31, 32, 33, 100, 1000, 10000]) func `elements are visited in order`(count: Int) {
        for numbers in [Self.numbers(count), Array(0 ..< count), (0 ..< count).reversed(), Array(repeating: 7, count: count)] {
            #expect(visit(.max, of: numbers).visited == numbers.sorted())
            #expect(visit(3, of: numbers).visited == Array(numbers.sorted().prefix(3)))
        }
    }

    @Test func `visiting a few elements takes a few comparisons for each element`() {
        let numbers = Self.numbers(10000)

        #expect(visit(1, of: numbers).comparisons < 40000)
        #expect(visit(100, of: numbers).comparisons < 40000)
    }

    @Test func `visiting every element takes about as many comparisons as sorting`() {
        let numbers = Self.numbers(10000)
        var sortingComparisons = 0
        _ = numbers.sorted { sortingComparisons += 1; return $0 < $1 }

        #expect(visit(.max, of: numbers).comparisons < sortingComparisons * 13 / 10)
    }
}
