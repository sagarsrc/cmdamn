import Foundation

/// Selection survives catalog refreshes. Number keys resolve a complete move,
/// with source selection retained after each move.
public struct OverviewKeyboardState {
    public init() {}
    public enum Pane: Hashable { case uncategorized, categorized }
    public struct MoveRequest: Equatable {
        public let windowID: UInt32
        /// Nil means move to Uncategorized.
        public let workspaceID: UUID?
    }
    private struct PreparedMove {
        let pane: Pane
        let windowID: UInt32
        let neighbors: [UInt32]
    }
    public private(set) var pane: Pane = .uncategorized
    public private(set) var destinationID: UUID?
    private var windows: [Pane: [UInt32]] = [:]
    private var selections: [Pane: UInt32] = [:]
    private var destinations: [UUID] = []
    private var preparedMove: PreparedMove?
    private var workspaceWindows: [[UInt32]] = []
    private var emptyWorkspaceID: UUID?

    public var selectedWorkspaceIndex: Int? {
        guard pane == .categorized else { return nil }
        if let emptyWorkspaceID { return destinations.firstIndex(of: emptyWorkspaceID) }
        return workspaceWindows.firstIndex { $0.contains(selectedWindowID ?? 0) }
    }
    // A sole categorized row may remain in the same pane after moving to a
    // different workspace. Do not let periodic refresh select it again.
    private var excludedAfterMove: [Pane: UInt32] = [:]

    public var selectedWindowID: UInt32? { pane == .categorized && emptyWorkspaceID != nil ? nil : selections[pane] }

    public mutating func update(uncategorized: [UInt32], categorized: [UInt32], destinations: [UUID], activeDestination: UUID?, workspaceWindows: [[UInt32]] = []) {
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
        self.workspaceWindows = workspaceWindows
        if let id = emptyWorkspaceID {
            if let index = destinations.firstIndex(of: id), workspaceWindows.indices.contains(index) {
                // Keep the same workspace when its first window appears.
                if let first = workspaceWindows[index].first {
                    selections[.categorized] = first
                    emptyWorkspaceID = nil
                }
            } else { emptyWorkspaceID = nil }
        }
        if destinationID == nil || !destinations.contains(destinationID!) {
            destinationID = activeDestination.flatMap { destinations.contains($0) ? $0 : nil } ?? destinations.first
        }
    }

    public mutating func focus(_ pane: Pane) { self.pane = pane; emptyWorkspaceID = nil }

    /// Browse workspace groups without activating them or changing move destinations.
    public mutating func moveWorkspace(by offset: Int) {
        guard !workspaceWindows.isEmpty, offset != 0 else { return }
        let current = pane == .uncategorized ? -1 : selectedWorkspaceIndex ?? -1
        let next = max(-1, min(workspaceWindows.count - 1, current + offset))
        if next == -1 { focus(.uncategorized); return }
        pane = .categorized
        excludedAfterMove[.categorized] = nil
        if let first = workspaceWindows[next].first {
            selections[.categorized] = first
            emptyWorkspaceID = nil
        } else if destinations.indices.contains(next) {
            emptyWorkspaceID = destinations[next]
        }
    }

    public mutating func moveSelection(by offset: Int) {
        let items = windows[pane] ?? []
        guard offset != 0 else { return }
        if emptyWorkspaceID != nil, pane == .categorized {
            moveWorkspace(by: offset > 0 ? 1 : -1)
            return
        }
        guard !items.isEmpty else {
            let other: Pane = pane == .uncategorized ? .categorized : .uncategorized
            if windows[other]?.isEmpty == false { focus(other) }
            return
        }
        excludedAfterMove[pane] = nil
        if let id = selectedWindowID, let index = items.firstIndex(of: id) {
            let next = index + offset
            if next >= items.count, pane == .uncategorized, let first = windows[.categorized]?.first {
                pane = .categorized
                selections[pane] = first
            } else if next < 0, pane == .categorized, let last = windows[.uncategorized]?.last {
                pane = .uncategorized
                selections[pane] = last
            } else {
                selections[pane] = items[max(0, min(items.count - 1, next))]
            }
        } else {
            selections[pane] = offset < 0 ? items.last : items.first
        }
    }

    @discardableResult public mutating func selectWindow(_ id: UInt32) -> Bool {
        for candidate in [Pane.uncategorized, .categorized] where windows[candidate]?.contains(id) == true {
            pane = candidate
            emptyWorkspaceID = nil
            selections[candidate] = id
            excludedAfterMove[candidate] = nil
            return true
        }
        return false
    }

    /// Resolve the destination directly from a number key. No second chord or
    /// destination-selection step is required. Invalid slots cannot mutate state.
    public func moveRequest(number: Int) -> MoveRequest? {
        guard let windowID = selectedWindowID else { return nil }
        if number == 0 { return MoveRequest(windowID: windowID, workspaceID: nil) }
        guard (1...9).contains(number), destinations.indices.contains(number - 1) else { return nil }
        return MoveRequest(windowID: windowID, workspaceID: destinations[number - 1])
    }

    /// Call immediately before a synchronous move so its first render can retain
    /// the source selection even when the moved row remains in this pane.
    public mutating func prepareForMove(windowID: UInt32) {
        guard let items = windows[pane], let index = items.firstIndex(of: windowID) else { return }
        let following = Array(items.dropFirst(index + 1))
        let preceding = Array(items.prefix(index).reversed())
        preparedMove = PreparedMove(pane: pane, windowID: windowID, neighbors: following + preceding)
    }

    /// A failed store operation leaves the source list and selection unchanged.
    public mutating func cancelPreparedMove() { preparedMove = nil }

    @discardableResult public mutating func chooseDestination(number: Int) -> Bool {
        guard (1...9).contains(number), destinations.indices.contains(number - 1) else { return false }
        destinationID = destinations[number - 1]
        return true
    }

    @discardableResult public mutating func chooseDestination(id: UUID) -> Bool {
        guard destinations.contains(id) else { return false }
        destinationID = id
        return true
    }

    public static func runChecks() {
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

        let empty = UUID()
        state.update(uncategorized: [1, 2], categorized: [3, 4, 5], destinations: [first, empty, second], activeDestination: first,
                     workspaceWindows: [[3, 4], [], [5]])
        state.focus(.uncategorized)
        state.selectWindow(2)
        state.moveSelection(by: 1)
        precondition(state.pane == .categorized && state.selectedWindowID == 3, "Down continues into the next pane")
        state.moveSelection(by: -1)
        precondition(state.pane == .uncategorized && state.selectedWindowID == 2, "Up returns to the preceding pane")
        state.moveWorkspace(by: 1)
        precondition(state.selectedWindowID == 3 && state.selectedWorkspaceIndex == 0)
        state.moveWorkspace(by: 1)
        precondition(state.selectedWindowID == nil && state.selectedWorkspaceIndex == 1, "Empty workspaces remain keyboard reachable")
        precondition(state.moveRequest(number: 3) == nil, "An empty workspace cannot move an unrelated window")
        state.update(uncategorized: [1, 2], categorized: [3, 4, 5], destinations: [first, empty, second], activeDestination: first,
                     workspaceWindows: [[3, 4], [], [5]])
        precondition(state.selectedWindowID == nil && state.selectedWorkspaceIndex == 1, "Refresh retains empty workspace focus")
        state.moveWorkspace(by: 1)
        precondition(state.selectedWindowID == 5 && state.destinationID == first, "Browsing must preserve the move destination")
        state.moveWorkspace(by: 1)
        precondition(state.selectedWindowID == 5, "Workspace navigation clamps at the final group")
        state.moveWorkspace(by: -1)
        state.moveSelection(by: -1)
        precondition(state.selectedWindowID == 3, "Arrow navigation can leave an empty workspace")
        state.update(uncategorized: [], categorized: [], destinations: [], activeDestination: nil, workspaceWindows: [])
        state.moveSelection(by: 1)
        state.moveWorkspace(by: 1)
        precondition(state.selectedWindowID == nil && state.selectedWorkspaceIndex == nil)

    }
}
