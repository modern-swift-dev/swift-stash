extension Array {

    /// Calls a closure with the elements in order until it returns `false`, sorting only a small
    /// share of them when few are visited.
    ///
    /// Visiting a few elements of a large array takes a few comparisons for each element, and
    /// visiting all of them takes about as long as sorting the array.
    func visitInOrder(by areInIncreasingOrder: (Element, Element) -> Bool, _ visit: (Element) -> Bool) {
        // Separate roughly the first sixteenth of the elements, going by a sample of them.
        let sample = stride(from: 0, to: count, by: Swift.max(1, count / 64)).map { self[$0] }.sorted(by: areInIncreasingOrder)
        guard !sample.isEmpty else {
            return
        }
        let pivot = sample[sample.count / 16]
        var elements = self
        let split = elements.partition { !areInIncreasingOrder($0, pivot) }
        for group in [elements[..<split], elements[split...]] {
            for element in group.sorted(by: areInIncreasingOrder) {
                guard visit(element) else {
                    return
                }
            }
        }
    }
}
