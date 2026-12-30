public struct SwitcherViewport: Sendable {
    public private(set) var indices: [Int] = []
    private var count = 0
    private var capacity = 1
    private var externalStart: Int?

    public init() {}

    public mutating func reveal(selection: Int, count: Int, capacity: Int, externalStart: Int?) {
        if self.count == count, self.capacity == capacity, self.externalStart == externalStart,
           indices.contains(selection) { return }
        self.count = count
        self.capacity = capacity
        self.externalStart = externalStart
        guard (0..<count).contains(selection) else {
            indices = []
            return
        }

        let previousStart = indices.first ?? 0
        if let externalStart, selection < externalStart, capacity > 1 {
            // Leave room for a result from another workspace while browsing local matches.
            let localCapacity = min(externalStart, capacity - 1)
            let start = Self.start(revealing: selection, from: previousStart, count: externalStart, capacity: localCapacity)
            let externalEnd = min(count, externalStart + capacity - localCapacity)
            indices = Array(start..<(start + localCapacity)) + Array(externalStart..<externalEnd)
        } else {
            let start = Self.start(revealing: selection, from: previousStart, count: count, capacity: capacity)
            indices = Array(start..<min(count, start + capacity))
        }
    }

    /// Move the viewport and keep the selection visible for modifier release.
    public mutating func scroll(by rows: Int, selection: Int) -> Int? {
        guard let previousStart = indices.first else { return nil }
        let start = min(max(0, previousStart + rows), max(0, count - capacity))
        guard start != previousStart else { return nil }
        let end = min(count, start + capacity)
        indices = Array(start..<end)
        return min(max(selection, start), end - 1)
    }

    private static func start(revealing selection: Int, from start: Int, count: Int, capacity: Int) -> Int {
        let first = max(0, selection - capacity + 1)
        let last = min(selection, max(0, count - capacity))
        return min(max(start, first), last)
    }
}
