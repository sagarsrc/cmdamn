import Foundation

/// Callers serialize access. Discovery that began before a focus change cannot undo it.
public struct WindowRecency: Sendable {
    public private(set) var revision: UInt64 = 0
    private var order: [UInt32] = []
    private var pending: (id: UInt32, deadline: TimeInterval)?

    public init() {}

    public mutating func requested(_ id: UInt32, at time: TimeInterval) {
        revision &+= 1
        promote(id)
        pending = (id, time + 1)
    }

    public mutating func observed(_ id: UInt32, since revision: UInt64, at time: TimeInterval) {
        guard revision == self.revision else { return }
        if let pending, pending.id != id, time < pending.deadline { return }
        let confirmsPending = pending != nil
        pending = nil
        if confirmsPending || order.first != id { self.revision &+= 1; promote(id) }
    }

    public mutating func retain(_ ids: Set<UInt32>) {
        order.removeAll { !ids.contains($0) }
        if let pending, !ids.contains(pending.id) { self.pending = nil }
    }

    public func ordered(_ items: [WindowItem]) -> [WindowItem] {
        let ranks = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        return items.enumerated().sorted {
            let left = ranks[$0.element.id] ?? Int.max
            let right = ranks[$1.element.id] ?? Int.max
            return left == right ? $0.offset < $1.offset : left < right
        }.enumerated().map { index, entry in
            let item = entry.element
            return WindowItem(id: item.id, processIdentifier: item.processIdentifier,
                              applicationName: item.applicationName, title: item.title, lastSeenOrder: index,
                              sessionIdentifier: item.sessionIdentifier, windowNumber: item.windowNumber)
        }
    }

    private mutating func promote(_ id: UInt32) { order.removeAll { $0 == id }; order.insert(id, at: 0) }
}
