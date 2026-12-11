import AppKit
import CmdamnCore

/// Membership survives recency-only updates; ordered previews are frozen for each hold.
@MainActor
final class WorkspacePreviewCache {
    private var groups: [VirtualWorkspace] = []
    private var signature: [WindowItem] = []
    private var memberships: [UUID: Set<UInt32>] = [:]
    private var previews: [UUID?: [WindowItem]] = [:]
    private(set) var owners: [UInt32: UUID] = [:]
    private(set) var labels: [UInt32: String] = [:]

    func prepare(windows: [WindowItem], groups: [VirtualWorkspace], resolve: (UUID) -> [WindowItem]) {
        let signature = windows.map { item in
            WindowItem(id: item.id, processIdentifier: item.processIdentifier, applicationName: item.applicationName,
                       title: item.title, lastSeenOrder: 0, sessionIdentifier: item.sessionIdentifier, windowNumber: item.windowNumber)
        }.sorted { $0.id < $1.id }
        if signature != self.signature || groups != self.groups {
            self.signature = signature
            self.groups = groups
            memberships = [:]
            owners = [:]
            labels = Dictionary(uniqueKeysWithValues: windows.map { ($0.id, "Uncategorized") })
            for group in groups {
                let ids = Set(resolve(group.id).map(\.id))
                memberships[group.id] = ids
                for id in ids where owners[id] == nil { owners[id] = group.id; labels[id] = group.name }
            }
        }
        previews = [:]
        for group in groups { previews[group.id] = windows.filter { memberships[group.id]?.contains($0.id) == true } }
        previews[nil] = windows.filter { owners[$0.id] == nil }
    }

    func windows(in id: UUID?) -> [WindowItem] { previews[id] ?? [] }
}

extension WorkspacePreviewCache {
    static func runChecks() {
        let cache = WorkspacePreviewCache()
        var groups = [VirtualWorkspace(name: "First"), VirtualWorkspace(name: "Second")]
        var windows = (0..<3).map { WindowItem(id: UInt32($0 + 1), processIdentifier: -1, applicationName: "Fixture", title: "Window \($0)", lastSeenOrder: $0) }
        var resolutions = 0
        func prepare() {
            cache.prepare(windows: windows, groups: groups) { id in
                resolutions += 1
                return id == groups[0].id ? windows.filter { $0.id != 3 } : []
            }
        }
        prepare()
        precondition(resolutions == 2 && cache.windows(in: nil).map(\.id) == [3])
        for index in 0..<1000 {
            _ = cache.windows(in: groups[index % 2].id)
        }
        precondition(resolutions == 2, "Left/Right preview lookups must not resolve window ownership again")
        windows.reverse()
        prepare()
        precondition(resolutions == 2 && cache.windows(in: groups[0].id).map(\.id) == [2, 1],
                     "Recency changes reuse membership while refreshing window order")
        let item = windows[0]
        windows[0] = WindowItem(id: item.id, processIdentifier: item.processIdentifier, applicationName: item.applicationName, title: "Changed title", lastSeenOrder: 0)
        prepare()
        precondition(resolutions == 4, "Changed window identities invalidate membership")
        groups[0].name = "Renamed"
        prepare()
        precondition(resolutions == 6 && cache.labels[1] == "Renamed", "Workspace edits invalidate previews")
        windows.removeAll { $0.id == 2 }
        prepare()
        precondition(cache.windows(in: groups[0].id).map(\.id) == [1], "Closed windows disappear on the next presentation")
    }
}
