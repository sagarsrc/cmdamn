import AppKit
import CmdamnCore

struct WorkspaceMember: Codable, Equatable {
    var bundleID: String
    var title: String
    var runtimeID: UInt32?
    var processIdentifier: Int32?
    var sessionIdentifier: String?
    var windowNumber: UInt32? = nil
}

struct VirtualWorkspace: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var members: [WorkspaceMember] = []
    var appBundleIDs: [String] = []
    var vscodeProject: VSCodeProject?
    // Individual opt-outs override an explicit all-current-and-future-app rule.
    var excludedMembers: [WorkspaceMember] = []

    enum CodingKeys: String, CodingKey { case id, name, members, appBundleIDs, excludedMembers, vscodeProject }

    init(id: UUID = UUID(), name: String, members: [WorkspaceMember] = [], appBundleIDs: [String] = [], excludedMembers: [WorkspaceMember] = [], vscodeProject: VSCodeProject? = nil) {
        self.id = id
        self.name = name
        self.members = members
        self.appBundleIDs = appBundleIDs
        self.excludedMembers = excludedMembers
        self.vscodeProject = vscodeProject
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        members = try values.decodeIfPresent([WorkspaceMember].self, forKey: .members) ?? []
        appBundleIDs = try values.decodeIfPresent([String].self, forKey: .appBundleIDs) ?? []
        excludedMembers = try values.decodeIfPresent([WorkspaceMember].self, forKey: .excludedMembers) ?? []
        vscodeProject = try values.decodeIfPresent(VSCodeProject.self, forKey: .vscodeProject)
    }
}

private struct WorkspaceSnapshot: Codable {
    var groups: [VirtualWorkspace]
    let activeID: UUID?
    let isUncategorizedActive: Bool
    let activationOrder: [String]
}

struct SavedWorkspaceLayout: Identifiable, Codable {
    let id: UUID
    let name: String
    let savedAt: Date
    fileprivate let snapshot: WorkspaceSnapshot
    var workspaces: [VirtualWorkspace] { snapshot.groups }
    var workspaceCount: Int { workspaces.count }
}

struct PreparedWorkspaceConfiguration {
    fileprivate let groups: [VirtualWorkspace]
    fileprivate let savedLayoutsData: Data
    fileprivate let groupsData: Data
    fileprivate let activeID: UUID?
    fileprivate let isUncategorizedActive: Bool
    fileprivate let activationOrder: [String]
}

@MainActor
final class WorkspaceStore: NSObject {
    static let uncategorizedActivationValue = "__uncategorized__"
    static let changedNotification = Notification.Name("com.sagarsarkale.cmdamn.workspaces.changed")
    static let activatedNotification = Notification.Name("com.sagarsarkale.cmdamn.workspaces.activated")
    static let manageNotification = Notification.Name("com.sagarsarkale.cmdamn.workspaces.manage")
    static let overviewNotification = Notification.Name("com.sagarsarkale.cmdamn.workspaces.overview")
    private(set) var groups: [VirtualWorkspace]
    private(set) var activeID: UUID?
    private(set) var isUncategorizedActive: Bool
    private(set) var activationOrder: [String]
    var onActivate: ((UUID) -> Void)?
    var onActivateUncategorized: (() -> Void)?
    var onManage: (() -> Void)?
    var onOverview: (() -> Void)?
    var onChange: (() -> Void)?
    private let defaults: UserDefaults
    private let broadcasts: Bool
    private let instanceID = UUID().uuidString
    // Automatic adoption is session-only. Remember explicit removals even when
    // the focus follower has not sampled that window yet; restart seeds anew.
    private var adoptionOptOuts: [WorkspaceMember] = []

    private static let resetBackupKey = "workspaceResetBackup.v1"
    private static let savedLayoutsKey = "workspaceLayouts.v1"

    init(defaults suppliedDefaults: UserDefaults? = nil, observeChanges: Bool = true) {
        // The app's own bundle domain is already UserDefaults.standard.
        // macOS rejects adding it as a suite from inside that same bundle.
        if let suppliedDefaults {
            defaults = suppliedDefaults
        } else if Bundle.main.bundleIdentifier == "com.sagarsarkale.cmdamn" {
            defaults = .standard
        } else {
            defaults = UserDefaults(suiteName: "com.sagarsarkale.cmdamn") ?? .standard
        }
        broadcasts = observeChanges
        if suppliedDefaults == nil, defaults.data(forKey: "workspaces.v1") == nil,
           let previous = UserDefaults.standard.data(forKey: "workspaces.v1") {
            defaults.set(previous, forKey: "workspaces.v1")
            defaults.set(UserDefaults.standard.string(forKey: "activeWorkspace"), forKey: "activeWorkspace")
        }
        let loadedGroups = (defaults.data(forKey: "workspaces.v1")
            .flatMap { try? JSONDecoder().decode([VirtualWorkspace].self, from: $0) }) ?? []
        let loadedActiveID = defaults.string(forKey: "activeWorkspace").flatMap(UUID.init(uuidString:))
        let loadedUncategorized = defaults.bool(forKey: "activeUncategorized")
        let resolvedUncategorized = loadedUncategorized || (loadedActiveID == nil && loadedGroups.count != 1)
        var resolvedActiveID = resolvedUncategorized ? nil : loadedActiveID
        var isResolvedUncategorized = resolvedUncategorized
        if !loadedUncategorized, loadedGroups.count == 1, loadedGroups[0].id != loadedActiveID {
            resolvedActiveID = loadedGroups[0].id
            isResolvedUncategorized = false
            defaults.set(resolvedActiveID?.uuidString, forKey: "activeWorkspace")
        }
        groups = Self.normalizedGroups(loadedGroups)
        activeID = resolvedActiveID
        isUncategorizedActive = isResolvedUncategorized
        activationOrder = Self.normalizedActivationOrder(
            defaults.stringArray(forKey: "workspaceActivationOrder") ?? [],
            groups: loadedGroups,
            activeID: resolvedActiveID,
            isUncategorizedActive: isResolvedUncategorized
        )
        super.init()
        if observeChanges {
            let center = DistributedNotificationCenter.default()
            center.addObserver(self, selector: #selector(receiveChange(_:)), name: Self.changedNotification, object: nil)
            center.addObserver(self, selector: #selector(receiveActivation(_:)), name: Self.activatedNotification, object: nil)
            center.addObserver(self, selector: #selector(receiveManage(_:)), name: Self.manageNotification, object: nil)
            center.addObserver(self, selector: #selector(receiveOverview(_:)), name: Self.overviewNotification, object: nil)
        }
    }

    deinit { DistributedNotificationCenter.default().removeObserver(self) }

    @discardableResult
    func create(name: String) -> UUID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !groups.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        groups.append(VirtualWorkspace(name: name))
        if groups.count == 1 {
            activeID = groups[0].id
            isUncategorizedActive = false
        }
        normalizeActivationOrder()
        save()
        return groups.last?.id
    }

    func remove(id: UUID) {
        groups.removeAll { $0.id == id }
        if activeID == id {
            activeID = nil
            isUncategorizedActive = true
        }
        normalizeActivationOrder()
        save()
    }

    /// Reset organization only. Existing application windows and keyboard,
    /// onboarding, and permission preferences remain untouched.
    @discardableResult
    func resetAllWorkspaces() -> Bool {
        // Preserve the previous backup when Reset is pressed again on an
        // already-empty workspace list.
        guard !groups.isEmpty else { return false }
        let snapshot = WorkspaceSnapshot(groups: groups, activeID: activeID,
            isUncategorizedActive: isUncategorizedActive, activationOrder: activationOrder)
        guard let data = try? JSONEncoder().encode(snapshot) else { return false }
        defaults.set(data, forKey: Self.resetBackupKey)
        defaults.synchronize()
        groups = []
        activeID = nil
        isUncategorizedActive = true
        activationOrder = [Self.uncategorizedActivationValue]
        // Publish only the completed reset. Do not call activateUncategorized:
        // resetting membership must never raise or switch application windows.
        save()
        return true
    }

    var canRestoreLastReset: Bool {
        groups.isEmpty && resetBackup != nil
    }

    /// Restore only into an empty organization, never over newly made groups.
    /// The backup is consumed after one restore and survives app relaunches.
    @discardableResult
    func restoreLastReset() -> Bool {
        guard groups.isEmpty, let snapshot = resetBackup else { return false }
        groups = Self.normalizedGroups(snapshot.groups)
        activeID = snapshot.activeID
        isUncategorizedActive = snapshot.isUncategorizedActive
        activationOrder = snapshot.activationOrder
        defaults.removeObject(forKey: Self.resetBackupKey)
        save()
        return true
    }

    private var resetBackup: WorkspaceSnapshot? {
        guard let data = defaults.data(forKey: Self.resetBackupKey),
              let snapshot = try? JSONDecoder().decode(WorkspaceSnapshot.self, from: data),
              !snapshot.groups.isEmpty else { return nil }
        return snapshot
    }

    var savedLayouts: [SavedWorkspaceLayout] {
        let layouts = defaults.data(forKey: Self.savedLayoutsKey)
            .flatMap { try? JSONDecoder().decode([SavedWorkspaceLayout].self, from: $0) } ?? []
        return layouts.sorted {
            let order = $0.name.caseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
    }

    @discardableResult
    func saveLayout(name: String) -> UUID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !savedLayouts.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        let layout = SavedWorkspaceLayout(id: UUID(), name: name, savedAt: Date(),
            snapshot: WorkspaceSnapshot(groups: groups, activeID: activeID,
                isUncategorizedActive: isUncategorizedActive, activationOrder: activationOrder))
        guard let data = try? JSONEncoder().encode(savedLayouts + [layout]) else { return nil }
        defaults.set(data, forKey: Self.savedLayoutsKey)
        publishChange()
        return layout.id
    }

    /// Update the layout explicitly chosen by Save, preserving its name and ID.
    @discardableResult
    func updateLayout(id: UUID) -> Bool {
        var layouts = savedLayouts
        guard let index = layouts.firstIndex(where: { $0.id == id }) else { return false }
        let previous = layouts[index]
        layouts[index] = SavedWorkspaceLayout(id: previous.id, name: previous.name, savedAt: Date(),
            snapshot: WorkspaceSnapshot(groups: groups, activeID: activeID,
                isUncategorizedActive: isUncategorizedActive, activationOrder: activationOrder))
        guard let data = try? JSONEncoder().encode(layouts) else { return false }
        defaults.set(data, forKey: Self.savedLayoutsKey)
        publishChange()
        return true
    }

    @discardableResult
    func restoreLayout(id: UUID, windows: [WindowItem] = []) -> Bool {
        guard let layout = savedLayouts.first(where: { $0.id == id }) else { return false }
        groups = layout.snapshot.groups
        activeID = layout.snapshot.activeID
        isUncategorizedActive = layout.snapshot.isUncategorizedActive
        activationOrder = layout.snapshot.activationOrder
        // In the same catalog session, a closed window cannot be identified by
        // its old runtime handle. Preserve exact live handles (including equal
        // titles), but allow absent handles to use the existing unique-title
        // repair policy. Earlier-session records already use that policy.
        let liveSessions = Set(windows.compactMap(\.sessionIdentifier))
        func restoreHint(_ saved: WorkspaceMember) -> WorkspaceMember {
            guard let session = saved.sessionIdentifier, liveSessions.contains(session) else { return saved }
            let exactLiveWindow = windows.contains {
                let live = identity($0)
                guard live.bundleID == saved.bundleID && live.processIdentifier == saved.processIdentifier else { return false }
                if let number = saved.windowNumber, let liveNumber = live.windowNumber { return number == liveNumber }
                return live.sessionIdentifier == session && live.runtimeID == saved.runtimeID
            }
            guard !exactLiveWindow else { return saved }
            var hint = saved
            hint.runtimeID = nil
            hint.processIdentifier = nil
            hint.sessionIdentifier = nil
            hint.windowNumber = nil
            return hint
        }
        for index in groups.indices {
            groups[index].members = groups[index].members.map(restoreHint)
            groups[index].excludedMembers = groups[index].excludedMembers.map(restoreHint)
        }
        _ = reconcileBindings(windows)
        save()
        return true
    }

    @discardableResult
    func removeSavedLayout(id: UUID) -> Bool {
        let existing = savedLayouts
        let remaining = existing.filter { $0.id != id }
        guard remaining.count != existing.count, let data = try? JSONEncoder().encode(remaining) else { return false }
        defaults.set(data, forKey: Self.savedLayoutsKey)
        publishChange()
        return true
    }

    /// Store the optional launch target separately from window membership.
    /// Setting a project never opens an app or assigns any windows.
    @discardableResult
    func setVSCodeProject(_ project: VSCodeProject?, for workspaceID: UUID) -> Bool {
        guard let index = groups.firstIndex(where: { $0.id == workspaceID }) else { return false }
        guard groups[index].vscodeProject != project else { return true }
        groups[index].vscodeProject = project
        save()
        return true
    }

    func assign(_ window: WindowItem, to id: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        let member = identity(window)
        guard !groups.contains(where: { group in
            group.id != id && ((group.appBundleIDs.contains(member.bundleID)
                && !group.excludedMembers.contains(where: { sameWindow($0, member) }))
                || group.members.contains(where: { sameWindow($0, member) }))
        }) else { return }
        groups[index].excludedMembers.removeAll { sameWindow($0, member) }
        upsertMember(member, at: index)
        save()
    }

    func unassign(_ window: WindowItem, from id: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        preventAutomaticAdoption(of: window)
        removeMembership(window, at: index)
        save()
    }

    /// Move atomically, including out of an all-future-windows app rule.
    /// A nil destination returns the window to Uncategorized.
    @discardableResult
    func move(_ window: WindowItem, to id: UUID?) -> Bool {
        if let id, !groups.contains(where: { $0.id == id }) { return false }
        if id == nil { preventAutomaticAdoption(of: window) }
        for index in groups.indices where groups[index].id != id {
            removeMembership(window, at: index)
        }
        if let index = groups.firstIndex(where: { $0.id == id }) {
            let member = identity(window)
            groups[index].excludedMembers.removeAll { sameWindow($0, member) }
            upsertMember(member, at: index)
        }
        save()
        return true
    }

    func allowsAutomaticAdoption(of window: WindowItem) -> Bool {
        !adoptionOptOuts.contains { excludes($0, window: window) }
            && !groups.contains { group in
                group.excludedMembers.contains { excludes($0, window: window) }
            }
    }

    private func preventAutomaticAdoption(of window: WindowItem) {
        let member = identity(window)
        adoptionOptOuts.removeAll { sameWindow($0, member) }
        adoptionOptOuts.append(member)
    }

    func removeUnavailableMember(_ member: WorkspaceMember, from id: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[index].members.removeAll { $0 == member }
        save()
    }

    private func upsertMember(_ member: WorkspaceMember, at index: Int) {
        if let existing = groups[index].members.firstIndex(where: { sameWindow($0, member) }) {
            groups[index].members.removeAll { sameWindow($0, member) }
            groups[index].members.insert(member, at: min(existing, groups[index].members.count))
        } else { groups[index].members.append(member) }
    }

    private func removeMembership(_ window: WindowItem, at index: Int) {
        let member = identity(window)
        groups[index].members.removeAll { sameWindow($0, member) }
        if groups[index].appBundleIDs.contains(member.bundleID),
           !groups[index].excludedMembers.contains(where: { sameWindow($0, member) }) {
            groups[index].excludedMembers.append(member)
        }
    }

    func windows(in id: UUID, from windows: [WindowItem]) -> [WindowItem] {
        guard let group = groups.first(where: { $0.id == id }) else { return [] }
        return windows.filter { window in
            let member = identity(window)
            if group.excludedMembers.contains(where: { excludes($0, window: window) }) { return false }
            if group.appBundleIDs.contains(member.bundleID) { return true }
            return group.members.contains { matches($0, window: window, from: windows) }
        }
    }

    func uncategorizedWindows(from windows: [WindowItem]) -> [WindowItem] {
        let assigned = Set(groups.flatMap { self.windows(in: $0.id, from: windows).map(\.id) })
        return windows.filter { !assigned.contains($0.id) }
    }

    @discardableResult
    func saveWorkspace(id: UUID?, name: String, windows: [WindowItem], appBundleIDs: [String], preservedMembers: [WorkspaceMember] = []) -> UUID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !groups.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        let workspaceID = id ?? UUID()
        let isNewWorkspace = !groups.contains { $0.id == workspaceID }
        let availableWindows = windows.filter { window in owner(of: window, excluding: workspaceID, from: windows) == nil }
        let otherGroups = groups.filter { $0.id != workspaceID }
        let claimedAppIDs = Set(otherGroups.flatMap { $0.appBundleIDs + $0.members.map(\.bundleID) })
        let existingAppIDs = groups.first { $0.id == workspaceID }?.appBundleIDs ?? []
        // An existing rule can coexist with individually moved opt-out windows.
        // Editing the source must not silently delete that rule.
        let availableAppIDs = appBundleIDs.filter { existingAppIDs.contains($0) || !claimedAppIDs.contains($0) }
        let selectedMembers = Self.uniqueMembers(availableWindows.map(identity) + preservedMembers)
        let exceptions = (groups.first { $0.id == workspaceID }?.excludedMembers ?? []).filter { excluded in
            availableAppIDs.contains(excluded.bundleID) && !selectedMembers.contains { sameWindow($0, excluded) }
        }
        let group = VirtualWorkspace(id: workspaceID, name: name, members: selectedMembers,
            appBundleIDs: Array(Set(availableAppIDs)).sorted(), excludedMembers: exceptions,
            vscodeProject: groups.first { $0.id == workspaceID }?.vscodeProject)
        if let index = groups.firstIndex(where: { $0.id == workspaceID }) { groups[index] = group }
        else { groups.append(group) }
        if isNewWorkspace && groups.count == 1 {
            activeID = workspaceID
            isUncategorizedActive = false
        }
        normalizeActivationOrder()
        save()
        return workspaceID
    }

    func reconcileWindowBindings(_ windows: [WindowItem]) {
        if reconcileBindings(windows) { save() }
    }

    private func reconcileBindings(_ windows: [WindowItem]) -> Bool {
        var changed = normalizeMembers()
        for groupIndex in groups.indices {
            for memberIndex in groups[groupIndex].members.indices {
                let saved = groups[groupIndex].members[memberIndex]
                let matches = windows.filter { self.matches(saved, window: $0, from: windows) }
                guard matches.count == 1, let window = matches.first else { continue }
                let updated = refreshedIdentity(window, preserving: saved)
                if saved != updated {
                    groups[groupIndex].members[memberIndex] = updated
                    changed = true
                }
            }
            for excludedIndex in groups[groupIndex].excludedMembers.indices {
                let saved = groups[groupIndex].excludedMembers[excludedIndex]
                let candidates = windows.filter { self.excludes(saved, window: $0) }
                if candidates.count == 1, let window = candidates.first {
                    let updated = refreshedIdentity(window, preserving: saved)
                    if saved != updated {
                        groups[groupIndex].excludedMembers[excludedIndex] = updated
                        changed = true
                    }
                }
            }
        }
        // Multiple historical hints in the same workspace may resolve to the
        // same live window. Keep one current identity, rather than manufacturing
        // repeated unavailable rows on every subsequent save/relaunch.
        return normalizeMembers() || changed
    }

    func unavailableMembers(in id: UUID, from windows: [WindowItem]) -> [WorkspaceMember] {
        guard let group = groups.first(where: { $0.id == id }) else { return [] }
        return group.members.filter { saved in
            let matches = windows.filter { self.matches(saved, window: $0, from: windows) }
            return matches.count != 1
        }
    }

    private func excludes(_ saved: WorkspaceMember, window: WindowItem) -> Bool {
        let live = identity(window)
        guard saved.bundleID == live.bundleID else { return false }
        if let session = saved.sessionIdentifier, session == live.sessionIdentifier {
            return saved.runtimeID == live.runtimeID && saved.processIdentifier == live.processIdentifier
        }
        if let savedNumber = saved.windowNumber, let liveNumber = live.windowNumber,
           saved.processIdentifier == live.processIdentifier {
            return savedNumber == liveNumber
        }
        // Negative intent survives an ambiguous restart: hold matching titles
        // out of an app rule until the user explicitly assigns them again.
        return saved.title == live.title
    }

    private func matches(_ saved: WorkspaceMember, window: WindowItem, from windows: [WindowItem]) -> Bool {
        let live = identity(window)
        guard saved.bundleID == live.bundleID else { return false }
        // Runtime IDs are stable and never reused within one catalog session.
        // A geometry-derived native number may be corrected when siblings close.
        if let session = saved.sessionIdentifier, session == live.sessionIdentifier {
            return saved.runtimeID == live.runtimeID && saved.processIdentifier == live.processIdentifier
        }
        if let savedNumber = saved.windowNumber, let liveNumber = live.windowNumber,
           saved.processIdentifier == live.processIdentifier {
            return savedNumber == liveNumber
        }
        guard saved.title == live.title else { return false }
        let liveMatches = windows.filter {
            let candidate = identity($0)
            return candidate.bundleID == saved.bundleID && candidate.title == saved.title
        }
        // Exact duplicates are normalized separately. Distinct historical
        // identities sharing a title remain ambiguous, even inside one group:
        // retain those hints rather than guessing which closed window survived.
        let savedMatches = groups.flatMap(\.members).filter {
            $0.bundleID == saved.bundleID && $0.title == saved.title
        }
        return liveMatches.count == 1 && savedMatches.count <= 1
    }

    private static func uniqueMembers(_ members: [WorkspaceMember]) -> [WorkspaceMember] {
        var result: [WorkspaceMember] = []
        for member in members {
            let duplicate = result.contains { existing in
                guard existing.bundleID == member.bundleID else { return false }
                if let session = member.sessionIdentifier, existing.sessionIdentifier == session,
                   let runtimeID = member.runtimeID, let pid = member.processIdentifier {
                    return existing.runtimeID == runtimeID && existing.processIdentifier == pid
                }
                if let number = member.windowNumber, let existingNumber = existing.windowNumber,
                   let pid = member.processIdentifier, existing.processIdentifier == pid {
                    return number == existingNumber
                }
                return existing == member
            }
            if !duplicate { result.append(member) }
        }
        return result
    }

    private static func normalizedGroups(_ groups: [VirtualWorkspace]) -> [VirtualWorkspace] {
        groups.map { group in
            var result = group
            result.members = uniqueMembers(group.members)
            result.excludedMembers = uniqueMembers(group.excludedMembers)
            return result
        }
    }

    private func normalizeMembers() -> Bool {
        var changed = false
        for index in groups.indices {
            let members = Self.uniqueMembers(groups[index].members)
            let exclusions = Self.uniqueMembers(groups[index].excludedMembers)
            if members != groups[index].members || exclusions != groups[index].excludedMembers {
                groups[index].members = members
                groups[index].excludedMembers = exclusions
                changed = true
            }
        }
        return changed
    }

    private func sameWindow(_ left: WorkspaceMember, _ right: WorkspaceMember) -> Bool {
        if let session = left.sessionIdentifier, session == right.sessionIdentifier {
            return left.bundleID == right.bundleID && left.runtimeID == right.runtimeID && left.processIdentifier == right.processIdentifier
        }
        if left.bundleID == right.bundleID, let leftNumber = left.windowNumber, let rightNumber = right.windowNumber,
           left.processIdentifier == right.processIdentifier {
            return leftNumber == rightNumber
        }
        return left.bundleID == right.bundleID && left.title == right.title
    }

    func assignApp(bundleID: String, to id: UUID) {
        guard !bundleID.isEmpty, let index = groups.firstIndex(where: { $0.id == id }) else { return }
        guard appOwnershipConflicts(bundleID: bundleID, excluding: id).isEmpty else { return }
        if !groups[index].appBundleIDs.contains(bundleID) { groups[index].appBundleIDs.append(bundleID) }
        save()
    }

    func unassignApp(bundleID: String, from id: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[index].appBundleIDs.removeAll { $0 == bundleID }
        groups[index].excludedMembers.removeAll { $0.bundleID == bundleID }
        save()
    }

    func group(named name: String) -> VirtualWorkspace? {
        groups.first { $0.name.caseInsensitiveCompare(name) == .orderedSame || $0.id.uuidString == name }
    }

    func owner(of window: WindowItem, excluding workspaceID: UUID?, from windows: [WindowItem]) -> VirtualWorkspace? {
        groups.first { group in
            guard group.id != workspaceID else { return false }
            return self.windows(in: group.id, from: windows).contains(where: { $0.id == window.id })
        }
    }

    func appRuleOwner(bundleID: String, excluding workspaceID: UUID?) -> VirtualWorkspace? {
        groups.first { $0.id != workspaceID && $0.appBundleIDs.contains(bundleID) }
    }

    func appOwnershipConflicts(bundleID: String, excluding workspaceID: UUID?) -> [VirtualWorkspace] {
        groups.filter { group in
            group.id != workspaceID
                && (group.appBundleIDs.contains(bundleID) || group.members.contains(where: { $0.bundleID == bundleID }))
        }
    }

    /// Accept an observed external focus without performing an activation.
    /// True also includes an already-current scope; that no-op does not publish
    /// or reorder history. Unknown/stale catalog items and ambiguous ownership
    /// are ignored rather than inferred from an application name.
    @discardableResult
    func followFocusedWindow(_ window: WindowItem, from windows: [WindowItem]) -> Bool {
        guard windows.contains(where: {
            $0.id == window.id && $0.processIdentifier == window.processIdentifier
                && $0.sessionIdentifier == window.sessionIdentifier
        }) else { return false }
        let owners = groups.filter { group in
            self.windows(in: group.id, from: windows).contains {
                $0.id == window.id && $0.processIdentifier == window.processIdentifier
            }
        }
        guard owners.count <= 1 else { return false }
        let focusedWorkspaceID = owners.first?.id
        let focusedUncategorized = focusedWorkspaceID == nil
        guard activeID != focusedWorkspaceID || isUncategorizedActive != focusedUncategorized else { return true }
        activeID = focusedWorkspaceID
        isUncategorizedActive = focusedUncategorized
        promoteActivation(focusedWorkspaceID?.uuidString ?? Self.uncategorizedActivationValue)
        save()
        return true
    }

    func exportConfigurationState() -> PortableWorkspaceState {
        PortableWorkspaceState(workspaces: groups.map(PortableWorkspace.init),
            activeWorkspaceID: activeID, activeUncategorized: isUncategorizedActive,
            activationOrder: activationOrder,
            savedLayouts: savedLayouts.map { layout in
                PortableSavedLayout(id: layout.id, name: layout.name, savedAt: layout.savedAt,
                    workspaces: layout.snapshot.groups.map(PortableWorkspace.init),
                    activeWorkspaceID: layout.snapshot.activeID,
                    activeUncategorized: layout.snapshot.isUncategorizedActive,
                    activationOrder: layout.snapshot.activationOrder)
            })
    }

    /// Validation and both encodings complete before replacing any persisted
    /// organization. Preferences/import UI owns confirmation outside this API.
    func prepareConfigurationState(_ state: PortableWorkspaceState) throws -> PreparedWorkspaceConfiguration {
        try state.validate()
        let importedGroups = Self.normalizedGroups(state.workspaces.map(\.workspace))
        let importedLayouts = state.savedLayouts.map { layout in
            SavedWorkspaceLayout(id: layout.id, name: layout.name, savedAt: layout.savedAt,
                snapshot: WorkspaceSnapshot(groups: Self.normalizedGroups(layout.workspaces.map(\.workspace)),
                    activeID: layout.activeWorkspaceID, isUncategorizedActive: layout.activeUncategorized,
                    activationOrder: layout.activationOrder))
        }
        let groupsData = try JSONEncoder().encode(importedGroups)
        let layoutsData = try JSONEncoder().encode(importedLayouts)
        let importedOrder = Self.normalizedActivationOrder(state.activationOrder, groups: importedGroups,
            activeID: state.activeWorkspaceID, isUncategorizedActive: state.activeUncategorized)
        return PreparedWorkspaceConfiguration(groups: importedGroups, savedLayoutsData: layoutsData,
            groupsData: groupsData, activeID: state.activeWorkspaceID,
            isUncategorizedActive: state.activeUncategorized, activationOrder: importedOrder)
    }

    func applyPreparedConfigurationState(_ prepared: PreparedWorkspaceConfiguration) {
        groups = prepared.groups
        activeID = prepared.activeID
        isUncategorizedActive = prepared.isUncategorizedActive
        activationOrder = prepared.activationOrder
        defaults.set(prepared.groupsData, forKey: "workspaces.v1")
        defaults.set(prepared.savedLayoutsData, forKey: Self.savedLayoutsKey)
        defaults.set(activeID?.uuidString, forKey: "activeWorkspace")
        defaults.set(isUncategorizedActive, forKey: "activeUncategorized")
        defaults.set(activationOrder, forKey: "workspaceActivationOrder")
        publishChange()
    }

    func applyConfigurationState(_ state: PortableWorkspaceState) throws {
        applyPreparedConfigurationState(try prepareConfigurationState(state))
    }

    /// Recover the window-cycle scope without raising windows before selection.
    @discardableResult
    func fallbackFromEmptyUncategorized(from windows: [WindowItem]) -> UUID? {
        guard isUncategorizedActive, uncategorizedWindows(from: windows).isEmpty else { return nil }
        let fallback = activationOrder.compactMap(UUID.init(uuidString:)).first { id in
            groups.contains(where: { $0.id == id }) && !self.windows(in: id, from: windows).isEmpty
        }
        guard let fallback else { return nil }
        activeID = fallback
        isUncategorizedActive = false
        promoteActivation(fallback.uuidString)
        save()
        return fallback
    }

    func activate(id: UUID) {
        guard groups.contains(where: { $0.id == id }) else { return }
        activeID = id
        isUncategorizedActive = false
        promoteActivation(id.uuidString)
        save()
        onActivate?(id)
        if broadcasts {
            DistributedNotificationCenter.default().postNotificationName(Self.activatedNotification, object: instanceID,
                userInfo: ["workspaceID": id.uuidString], deliverImmediately: true)
        }
    }

    func activateUncategorized() {
        activeID = nil
        isUncategorizedActive = true
        promoteActivation(Self.uncategorizedActivationValue)
        save()
        onActivateUncategorized?()
        if broadcasts {
            DistributedNotificationCenter.default().postNotificationName(
                Self.activatedNotification,
                object: instanceID,
                userInfo: ["workspaceID": Self.uncategorizedActivationValue],
                deliverImmediately: true
            )
        }
    }

    private func refreshedIdentity(_ window: WindowItem, preserving saved: WorkspaceMember) -> WorkspaceMember {
        var updated = identity(window)
        if updated.windowNumber == nil, saved.sessionIdentifier == updated.sessionIdentifier,
           saved.runtimeID == updated.runtimeID && saved.processIdentifier == updated.processIdentifier {
            updated.windowNumber = saved.windowNumber
        }
        return updated
    }

    private func identity(_ window: WindowItem) -> WorkspaceMember {
        WorkspaceMember(bundleID: NSRunningApplication(processIdentifier: window.processIdentifier)?.bundleIdentifier ?? window.applicationName, title: window.title,
            runtimeID: window.id, processIdentifier: window.processIdentifier, sessionIdentifier: window.sessionIdentifier,
            windowNumber: window.windowNumber)
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(groups), forKey: "workspaces.v1")
        defaults.set(activeID?.uuidString, forKey: "activeWorkspace")
        defaults.set(isUncategorizedActive, forKey: "activeUncategorized")
        defaults.set(activationOrder, forKey: "workspaceActivationOrder")
        publishChange()
    }

    private func publishChange() {
        defaults.synchronize()
        onChange?()
        if broadcasts {
            DistributedNotificationCenter.default().postNotificationName(Self.changedNotification, object: instanceID,
                userInfo: nil, deliverImmediately: true)
        }
    }

    func reload() {
        defaults.synchronize()
        groups = Self.normalizedGroups(defaults.data(forKey: "workspaces.v1")
            .flatMap { try? JSONDecoder().decode([VirtualWorkspace].self, from: $0) } ?? [])
        activeID = defaults.string(forKey: "activeWorkspace").flatMap(UUID.init(uuidString:))
        isUncategorizedActive = defaults.bool(forKey: "activeUncategorized") || activeID == nil
        if isUncategorizedActive { activeID = nil }
        activationOrder = Self.normalizedActivationOrder(
            defaults.stringArray(forKey: "workspaceActivationOrder") ?? [],
            groups: groups,
            activeID: activeID,
            isUncategorizedActive: isUncategorizedActive
        )
        onChange?()
    }

    private func promoteActivation(_ value: String) {
        activationOrder.removeAll { $0 == value }
        activationOrder.insert(value, at: 0)
        normalizeActivationOrder()
    }

    private func normalizeActivationOrder() {
        activationOrder = Self.normalizedActivationOrder(
            activationOrder,
            groups: groups,
            activeID: activeID,
            isUncategorizedActive: isUncategorizedActive
        )
    }

    private static func normalizedActivationOrder(
        _ saved: [String],
        groups: [VirtualWorkspace],
        activeID: UUID?,
        isUncategorizedActive: Bool
    ) -> [String] {
        let available = groups.map { $0.id.uuidString } + [Self.uncategorizedActivationValue]
        let current = isUncategorizedActive ? Self.uncategorizedActivationValue : activeID?.uuidString
        var result: [String] = []
        for value in [current].compactMap({ $0 }) + saved + available
            where available.contains(value) && !result.contains(value) {
            result.append(value)
        }
        return result
    }

    @objc private func receiveChange(_ notification: Notification) {
        guard notification.object as? String != instanceID else { return }
        reload()
    }

    @objc private func receiveActivation(_ notification: Notification) {
        guard notification.object as? String != instanceID,
              let value = notification.userInfo?["workspaceID"] as? String else { return }
        if value == Self.uncategorizedActivationValue {
            reload()
            onActivateUncategorized?()
            return
        }
        guard let id = UUID(uuidString: value) else { return }
        reload()
        guard groups.contains(where: { $0.id == id }) else { return }
        onActivate?(id)
    }

    @objc private func receiveManage(_ notification: Notification) {
        guard notification.object as? String != instanceID else { return }
        onManage?()
    }

    @objc private func receiveOverview(_ notification: Notification) {
        guard notification.object as? String != instanceID else { return }
        onOverview?()
    }
}
