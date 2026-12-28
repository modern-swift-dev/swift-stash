/// The sum of nonnegative costs, which can exceed `Int.max` and stays exact as costs are removed.
struct TotalCost {

    /// The sum's low bits
    private var low: UInt = 0

    /// How many times the low bits have overflowed
    private var high = 0

    /// The sum, saturating at `Int.max` instead of overflowing.
    var clamped: Int {
        high == 0 ? Int(clamping: low) : .max
    }

    static func += (total: inout Self, cost: Int) {
        let (sum, overflow) = total.low.addingReportingOverflow(UInt(cost))
        total.low = sum
        total.high += overflow ? 1 : 0
    }

    static func -= (total: inout Self, cost: Int) {
        let (difference, overflow) = total.low.subtractingReportingOverflow(UInt(cost))
        total.low = difference
        total.high -= overflow ? 1 : 0
    }
}
