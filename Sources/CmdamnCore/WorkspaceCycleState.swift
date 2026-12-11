import Foundation

/// A browse-only snapshot. Selecting a destination never activates it.
public struct WorkspaceCycleState {
    public let workspaceIDs: [UUID?]
    public private(set) var selectedIndex: Int
    public var selection: UUID? { workspaceIDs[selectedIndex] }

    public init(workspaceIDs: [UUID], activeID: UUID?) {
        self.workspaceIDs = workspaceIDs.map(Optional.some) + [nil]
        selectedIndex = self.workspaceIDs.firstIndex { $0 == activeID } ?? workspaceIDs.count
    }

    public mutating func advance(backward: Bool) {
        selectedIndex = (selectedIndex + (backward ? workspaceIDs.count - 1 : 1)) % workspaceIDs.count
    }

    public mutating func select(index: Int) {
        guard workspaceIDs.indices.contains(index) else { return }
        selectedIndex = index
    }
}
