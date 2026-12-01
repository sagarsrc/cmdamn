import Foundation

/// Selection survives catalog refreshes. Number keys resolve a complete move,
/// with source selection retained after each move.
struct OverviewKeyboardState {
    enum Pane: Hashable { case uncategorized, categorized }
    struct MoveRequest: Equatable {
        let windowID: UInt32
        /// Nil means move to Uncategorized.
        let workspaceID: UUID?
    }
    private struct PreparedMove {
        let pane: Pane
        let windowID: UInt32
        let neighbors: [UInt32]
    }
    private(set) var pane: Pane = .uncategorized
    private(set) var destinationID: UUID?
    private var windows: [Pane: [UInt32]] = [:]
    private var selections: [Pane: UInt32] = [:]
    private var destinations: [UUID] = []
    private var preparedMove: PreparedMove?
    // A sole categorized row may remain in the same pane after moving to a
    // different workspace. Do not let periodic refresh select it again.
    private var excludedAfterMove: [Pane: UInt32] = [:]

    var selectedWindowID: UInt32? { selections[pane] }

    mutating func update(uncategorized: [UInt32], categorized: [UInt32], destinations: [UUID], activeDestination: UUID?) {
        let pending = preparedMove
        preparedMove = nil
        for (pane, incoming) in [(Pane.uncategorized, uncategorized), (.categorized, categorized)] {
            let old = windows[pane] ?? []
            let selected = selections[pane]
            if let pending, pending.pane == pane {
                // Pick the next old source neighbor before considering a newly
                // sorted row. This also works when the moved ID remains in the
                // categorized pane under another workspace heading.
                selections[pane] = pending.neighbors.first(where: incoming.contains)
                    ?? incoming.first(where: { $0 != pending.windowID })
                excludedAfterMove[pane] = incoming.contains(pending.windowID) ? pending.windowID : nil
            } else if let selected, incoming.contains(selected) {
                selections[pane] = selected
            } else {
                let excluded = excludedAfterMove[pane]
                let eligible = incoming.filter { $0 != excluded }
                let index = selected.flatMap { old.firstIndex(of: $0) } ?? 0
                selections[pane] = eligible.isEmpty ? nil : eligible[min(index, eligible.count - 1)]
                if let excluded, !incoming.contains(excluded) { excludedAfterMove[pane] = nil }
            }
            windows[pane] = incoming
        }
        self.destinations = destinations
        if destinationID == nil || !destinations.contains(destinationID!) {
            destinationID = activeDestination.flatMap { destinations.contains($0) ? $0 : nil } ?? destinations.first
        }
    }

    mutating func focus(_ pane: Pane) { self.pane = pane }

    mutating func moveSelection(by offset: Int) {
        let items = windows[pane] ?? []
        guard !items.isEmpty, offset != 0 else { return }
        excludedAfterMove[pane] = nil
        if let id = selectedWindowID, let index = items.firstIndex(of: id) {
            selections[pane] = items[max(0, min(items.count - 1, index + offset))]
        } else {
            selections[pane] = offset < 0 ? items.last : items.first
        }
    }

    @discardableResult mutating func selectWindow(_ id: UInt32) -> Bool {
        for candidate in [Pane.uncategorized, .categorized] where windows[candidate]?.contains(id) == true {
            pane = candidate
            selections[candidate] = id
            excludedAfterMove[candidate] = nil
            return true
        }
        return false
    }

    /// Resolve the destination directly from a number key. No second chord or
    /// destination-selection step is required. Invalid slots cannot mutate state.
    func moveRequest(number: Int) -> MoveRequest? {
        guard let windowID = selectedWindowID else { return nil }
        if number == 0 { return MoveRequest(windowID: windowID, workspaceID: nil) }
        guard (1...9).contains(number), destinations.indices.contains(number - 1) else { return nil }
        return MoveRequest(windowID: windowID, workspaceID: destinations[number - 1])
    }

    /// Call immediately before a synchronous move so its first render can retain
    /// the source selection even when the moved row remains in this pane.
    mutating func prepareForMove(windowID: UInt32) {
        guard let items = windows[pane], let index = items.firstIndex(of: windowID) else { return }
        let following = Array(items.dropFirst(index + 1))
        let preceding = Array(items.prefix(index).reversed())
        preparedMove = PreparedMove(pane: pane, windowID: windowID, neighbors: following + preceding)
    }

    /// A failed store operation leaves the source list and selection unchanged.
    mutating func cancelPreparedMove() { preparedMove = nil }

    @discardableResult mutating func chooseDestination(number: Int) -> Bool {
        guard (1...9).contains(number), destinations.indices.contains(number - 1) else { return false }
        destinationID = destinations[number - 1]
        return true
    }

    @discardableResult mutating func chooseDestination(id: UUID) -> Bool {
        guard destinations.contains(id) else { return false }
        destinationID = id
        return true
    }

    static func runChecks() {
        let first = UUID(), second = UUID()
        var state = Self()
        state.update(uncategorized: [11, 12, 13], categorized: [21], destinations: [first, second], activeDestination: second)
        precondition(state.selectedWindowID == 11 && state.destinationID == second)
        precondition(state.moveRequest(number: 1) == MoveRequest(windowID: 11, workspaceID: first))
        precondition(state.moveRequest(number: 2) == MoveRequest(windowID: 11, workspaceID: second))
        precondition(state.moveRequest(number: 0) == MoveRequest(windowID: 11, workspaceID: nil))
        precondition(state.moveRequest(number: -1) == nil && state.moveRequest(number: 3) == nil && state.moveRequest(number: 10) == nil)
        precondition(state.selectedWindowID == 11 && state.destinationID == second, "Resolving a direct move must not alter selection or destination")
        state.moveSelection(by: 1)
        precondition(state.selectedWindowID == 12)
        precondition(state.chooseDestination(number: 1) && state.destinationID == first)
        state.prepareForMove(windowID: 12)
        state.update(uncategorized: [13, 11], categorized: [21, 12], destinations: [first, second], activeDestination: second)
        precondition(state.pane == .uncategorized && state.selectedWindowID == 13, "A moved row must select its next old source neighbor despite catalog reorder")
        state.update(uncategorized: [11, 13], categorized: [12, 21], destinations: [first, second], activeDestination: second)
        precondition(state.selectedWindowID == 13, "Periodic refresh must preserve selection by identity")
        state.prepareForMove(windowID: 13)
        state.update(uncategorized: [11], categorized: [21, 12, 13], destinations: [first, second], activeDestination: second)
        precondition(state.selectedWindowID == 11, "Moving the last row selects its prior source neighbor")
        state.prepareForMove(windowID: 11)
        state.update(uncategorized: [], categorized: [21, 12, 13, 11], destinations: [first, second], activeDestination: second)
        precondition(state.selectedWindowID == nil && state.pane == .uncategorized)
        precondition(state.moveRequest(number: 1) == nil, "An empty source cannot issue a move")
        state.focus(.categorized)
        precondition(state.selectWindow(12))
        state.prepareForMove(windowID: 12)
        state.update(uncategorized: [], categorized: [12, 21, 13, 11], destinations: [first, second], activeDestination: second)
        precondition(state.pane == .categorized && state.selectedWindowID == 13, "Moving between named groups must not follow the moved ID within the same pane")
        state.prepareForMove(windowID: 13)
        state.cancelPreparedMove()
        state.update(uncategorized: [], categorized: [12, 21, 13, 11], destinations: [first, second], activeDestination: second)
        precondition(state.selectedWindowID == 13, "A failed move must preserve the selected source row")
        state.prepareForMove(windowID: 13)
        state.update(uncategorized: [13], categorized: [21, 11, 12], destinations: [first, second], activeDestination: second)
        precondition(state.selectedWindowID == 11, "Unassigning must advance to the next old categorized row")
        state.focus(.uncategorized)
        precondition(state.selectedWindowID == 13, "Switching sides retains that side's own selection")
        state.update(uncategorized: [13], categorized: [21, 11, 12], destinations: [second], activeDestination: second)
        precondition(state.destinationID == second && state.moveRequest(number: 1)?.workspaceID == second, "Deleted destinations must recover and renumber safely")
        state.update(uncategorized: [], categorized: [99], destinations: [second], activeDestination: second)
        state.selectWindow(99)
        state.prepareForMove(windowID: 99)
        state.update(uncategorized: [], categorized: [99], destinations: [second], activeDestination: second)
        precondition(state.pane == .categorized && state.selectedWindowID == nil, "Moving a sole same-pane row must not follow it")
        state.update(uncategorized: [], categorized: [99], destinations: [second], activeDestination: second)
        precondition(state.selectedWindowID == nil, "Periodic renders must not select the sole moved row again")
        state.moveSelection(by: 1)
        precondition(state.selectedWindowID == 99, "A deliberate arrow press may select the moved row again")
        state.update(uncategorized: [], categorized: [], destinations: [], activeDestination: nil)
        precondition(state.selectedWindowID == nil && state.destinationID == nil)
    }
}
