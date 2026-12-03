import Foundation
import CoreGraphics

/// Portable hints deliberately omit process, AX session and WindowServer IDs.
struct PortableWindowHint: Codable, Equatable, Hashable {
    let bundleID: String
    let title: String
    init(bundleID: String, title: String) { self.bundleID = bundleID; self.title = title }
    init(_ member: WorkspaceMember) { bundleID = member.bundleID; title = member.title }
    var member: WorkspaceMember {
        WorkspaceMember(bundleID: bundleID, title: title, runtimeID: nil, processIdentifier: nil, sessionIdentifier: nil, windowNumber: nil)
    }
}

struct PortableWorkspace: Codable {
    let id: UUID
    let name: String
    let members: [PortableWindowHint]
    let appBundleIDs: [String]
    let excludedMembers: [PortableWindowHint]
    let vscodeProject: VSCodeProject?
    init(id: UUID, name: String, members: [PortableWindowHint] = [], appBundleIDs: [String] = [], excludedMembers: [PortableWindowHint] = [], vscodeProject: VSCodeProject? = nil) {
        self.id = id; self.name = name; self.members = members; self.appBundleIDs = appBundleIDs
        self.excludedMembers = excludedMembers; self.vscodeProject = vscodeProject
    }
    init(_ workspace: VirtualWorkspace) {
        self.init(id: workspace.id, name: workspace.name, members: Array(Set(workspace.members.map(PortableWindowHint.init))).sorted { ($0.bundleID, $0.title) < ($1.bundleID, $1.title) },
            appBundleIDs: workspace.appBundleIDs, excludedMembers: Array(Set(workspace.excludedMembers.map(PortableWindowHint.init))).sorted { ($0.bundleID, $0.title) < ($1.bundleID, $1.title) }, vscodeProject: workspace.vscodeProject)
    }
    var workspace: VirtualWorkspace {
        VirtualWorkspace(id: id, name: name, members: members.map(\.member), appBundleIDs: appBundleIDs,
            excludedMembers: excludedMembers.map(\.member), vscodeProject: vscodeProject)
    }
}

struct PortableSavedLayout: Codable {
    let id: UUID
    let name: String
    let savedAt: Date
    let workspaces: [PortableWorkspace]
    let activeWorkspaceID: UUID?
    let activeUncategorized: Bool
    let activationOrder: [String]
}

struct PortableWorkspaceState: Codable {
    let workspaces: [PortableWorkspace]
    let activeWorkspaceID: UUID?
    let activeUncategorized: Bool
    let activationOrder: [String]
    let savedLayouts: [PortableSavedLayout]

    @MainActor func validate() throws {
        try Self.validateWorkspaces(workspaces, activeID: activeWorkspaceID, uncategorized: activeUncategorized, order: activationOrder, context: "Current workspaces")
        try Self.uniqueNamesAndIDs(savedLayouts.map { ($0.id, $0.name) }, context: "Saved layouts")
        for layout in savedLayouts {
            guard layout.savedAt.timeIntervalSince1970.isFinite else { throw PreferencesConfigurationError.invalid("Invalid saved layout date.") }
            try Self.validateWorkspaces(layout.workspaces, activeID: layout.activeWorkspaceID, uncategorized: layout.activeUncategorized, order: layout.activationOrder, context: "Saved layout “\(layout.name)”")
        }
    }

    private static func uniqueNamesAndIDs(_ items: [(UUID, String)], context: String) throws {
        var ids = Set<UUID>(), names = Set<String>()
        for (id, name) in items {
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  name.rangeOfCharacter(from: .controlCharacters) == nil else { throw PreferencesConfigurationError.invalid("\(context): names must be nonempty and contain no control characters.") }
            guard ids.insert(id).inserted else { throw PreferencesConfigurationError.invalid("\(context): duplicate ID \(id).") }
            guard names.insert(name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))).inserted else {
                throw PreferencesConfigurationError.invalid("\(context): duplicate name “\(name)”.")
            }
        }
    }

    @MainActor private static func validateWorkspaces(_ workspaces: [PortableWorkspace], activeID: UUID?, uncategorized: Bool, order: [String], context: String) throws {
        try uniqueNamesAndIDs(workspaces.map { ($0.id, $0.name) }, context: context)
        let ids = Set(workspaces.map(\.id))
        guard uncategorized ? activeID == nil : activeID.map(ids.contains) == true else {
            throw PreferencesConfigurationError.invalid("\(context): active workspace must identify an existing workspace, or use activeUncategorized with no active ID.")
        }
        let allowedOrder = Set(ids.map(\.uuidString) + [WorkspaceStore.uncategorizedActivationValue])
        guard Set(order).count == order.count, order.allSatisfy(allowedOrder.contains) else {
            throw PreferencesConfigurationError.invalid("\(context): activation order contains duplicate or unknown workspace IDs.")
        }
        var ruleOwners: [String: UUID] = [:]
        for workspace in workspaces {
            guard Set(workspace.appBundleIDs).count == workspace.appBundleIDs.count else { throw PreferencesConfigurationError.invalid("\(context): duplicate app rule in “\(workspace.name)”.") }
            for bundleID in workspace.appBundleIDs {
                try validateText(bundleID, label: "Application ID")
                guard ruleOwners.updateValue(workspace.id, forKey: bundleID) == nil else { throw PreferencesConfigurationError.invalid("\(context): app rule \(bundleID) belongs to more than one workspace.") }
            }
            guard Set(workspace.members).count == workspace.members.count,
                  Set(workspace.excludedMembers).count == workspace.excludedMembers.count else {
                throw PreferencesConfigurationError.invalid("\(context): duplicate window hint in “\(workspace.name)”.")
            }
            for hint in workspace.members + workspace.excludedMembers {
                try validateText(hint.bundleID, label: "Window application ID")
            }
            for hint in workspace.members {
                guard !workspace.excludedMembers.contains(hint) else { throw PreferencesConfigurationError.invalid("\(context): a window cannot be both assigned and excluded in “\(workspace.name)”.") }

            }
            for hint in workspace.excludedMembers where !workspace.appBundleIDs.contains(hint.bundleID) {
                throw PreferencesConfigurationError.invalid("\(context): an exclusion requires a matching app rule in “\(workspace.name)”.")
            }
        }
        for workspace in workspaces {
            for hint in workspace.members {
                if let ruleOwner = ruleOwners[hint.bundleID], ruleOwner != workspace.id,
                   let owner = workspaces.first(where: { $0.id == ruleOwner }), !owner.excludedMembers.contains(hint) {
                    throw PreferencesConfigurationError.invalid("\(context): window “\(hint.title)” overlaps the app rule in “\(owner.name)” without an exclusion.")
                }
            }
        }
    }

    private static func validateText(_ text: String, label: String, allowEmpty: Bool = false) throws {
        guard (allowEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty), text.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw PreferencesConfigurationError.invalid("\(label) must contain valid text without control characters.")
        }
    }
}

struct PortableShortcutBinding: Codable {
    enum Modifier: String, Codable { case command, rightCommand, option, rightOption, control, shift }
    let key: String
    let modifiers: [Modifier]
    let enabled: Bool
    let gesture: ShortcutBinding.Gesture?
    init(_ binding: ShortcutBinding) throws {
        guard (0...127).contains(binding.keyCode) else { throw PreferencesConfigurationError.invalid("Unsupported shortcut key code \(binding.keyCode).") }
        self.key = ShortcutBinding.keyNames[binding.keyCode] ?? "Key \(binding.keyCode)"; enabled = binding.enabled
        gesture = binding.gesture
        var modifiers: [Modifier] = []
        if binding.flags.contains(.maskCommand) { modifiers.append(binding.rightCommand ? .rightCommand : .command) }
        if binding.flags.contains(.maskAlternate) { modifiers.append(binding.rightOption ? .rightOption : .option) }
        if binding.flags.contains(.maskControl) { modifiers.append(.control) }
        if binding.flags.contains(.maskShift) { modifiers.append(.shift) }
        self.modifiers = modifiers
    }
    func binding() throws -> ShortcutBinding {
        guard let code = ShortcutBinding.keyCode(forName: key),
              Set(modifiers.map(\.rawValue)).count == modifiers.count,
              !(modifiers.contains(.command) && modifiers.contains(.rightCommand)),
              !(modifiers.contains(.option) && modifiers.contains(.rightOption)) else {
            throw PreferencesConfigurationError.invalid("Invalid shortcut key or duplicate modifiers for “\(key)”.")
        }
        var flags: CGEventFlags = []
        for modifier in modifiers {
            switch modifier {
            case .command, .rightCommand: flags.insert(.maskCommand)
            case .option, .rightOption: flags.insert(.maskAlternate)
            case .control: flags.insert(.maskControl)
            case .shift: flags.insert(.maskShift)
            }
        }
        return ShortcutBinding(keyCode: code, modifiers: flags.rawValue, rightCommand: modifiers.contains(.rightCommand), enabled: enabled, rightOption: modifiers.contains(.rightOption), gesture: gesture)
    }
}

struct PortablePreferencesDocument: Codable {
    let schemaVersion: Int
    let workspaceState: PortableWorkspaceState
    let shortcuts: [String: PortableShortcutBinding]
    let hoverSelection: Bool
    let followFocusedWindowWorkspace: Bool
    let quickSaveLayoutID: UUID?
    let appearance: String?
}

struct PreparedPreferencesImport {
    fileprivate let document: PortablePreferencesDocument
    fileprivate let bindings: [ShortcutCommand: ShortcutBinding]
    fileprivate let workspacePlan: PreparedWorkspaceConfiguration
    fileprivate let shortcutPlan: ShortcutPreferences.PreparedBindings
    var summary: String {
        "Replace the current configuration with \(document.workspaceState.workspaces.count) workspaces, \(document.workspaceState.savedLayouts.count) saved layouts, and \(bindings.count) shortcut settings. Hover selection and workspace following will also be imported. Open windows and permissions stay unchanged. Ambiguous window titles may need reassignment."
    }
}

enum PreferencesConfigurationError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { switch self { case .invalid(let message): message } }
}

@MainActor
final class PreferencesConfigurationService {
    static let followFocusKey = "followFocusedWindowWorkspace"
    static let quickSaveKey = "workspaceLayout.quickSaveID.v1"
    private let store: WorkspaceStore
    private let shortcuts: ShortcutPreferences
    private let defaults: UserDefaults
    init(store: WorkspaceStore, shortcuts: ShortcutPreferences = .shared, defaults: UserDefaults = .standard) {
        self.store = store; self.shortcuts = shortcuts; self.defaults = defaults
    }

    func exportData() throws -> Data {
        let state = store.exportConfigurationState()
        let bindings = try Dictionary(uniqueKeysWithValues: shortcuts.allBindings.map { (command, binding) in
            (command.rawValue, try PortableShortcutBinding(binding))
        })
        let rawQuickSave = defaults.string(forKey: Self.quickSaveKey).flatMap(UUID.init(uuidString:))
        let quickSave = rawQuickSave.flatMap { id in state.savedLayouts.contains(where: { $0.id == id }) ? id : nil }
        let document = PortablePreferencesDocument(schemaVersion: 1, workspaceState: state, shortcuts: bindings,
            hoverSelection: defaults.object(forKey: SwitcherPreferences.hoverSelectionKey) as? Bool ?? true,
            followFocusedWindowWorkspace: defaults.object(forKey: Self.followFocusKey) as? Bool ?? true, quickSaveLayoutID: quickSave,
            appearance: NativeTheme.preference(in: defaults).rawValue)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(document)
    }

    func previewImport(_ data: Data) throws -> PreparedPreferencesImport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let document: PortablePreferencesDocument
        do { document = try decoder.decode(PortablePreferencesDocument.self, from: data) }
        catch { throw PreferencesConfigurationError.invalid("The JSON configuration could not be read: \(error.localizedDescription)") }
        guard document.schemaVersion == 1 else { throw PreferencesConfigurationError.invalid("Unsupported configuration version \(document.schemaVersion). This app supports version 1.") }
        if let appearance = document.appearance, NativeTheme.Appearance(rawValue: appearance) == nil {
            throw PreferencesConfigurationError.invalid("Appearance must be system, light, or dark.")
        }
        try document.workspaceState.validate()
        var proposed: [ShortcutCommand: ShortcutBinding] = [:]
        for (name, portable) in document.shortcuts {
            guard let command = ShortcutCommand(rawValue: name) else { throw PreferencesConfigurationError.invalid("Unknown shortcut command “\(name)”.") }
            proposed[command] = try portable.binding()
        }
        for command in ShortcutCommand.allCases where proposed[command] == nil { proposed[command] = command.defaultBinding }
        try ShortcutPreferences.validateBindings(proposed)
        if let quickSave = document.quickSaveLayoutID, !document.workspaceState.savedLayouts.contains(where: { $0.id == quickSave }) {
            throw PreferencesConfigurationError.invalid("The quick-save target must identify a saved layout in this file.")
        }
        let workspacePlan = try store.prepareConfigurationState(document.workspaceState)
        let shortcutPlan = try ShortcutPreferences.prepareBindings(proposed)
        return PreparedPreferencesImport(document: document, bindings: proposed, workspacePlan: workspacePlan, shortcutPlan: shortcutPlan)
    }

    func applyImport(_ prepared: PreparedPreferencesImport) throws {
        // Preview validated and encoded every payload into immutable plans.
        // Applying has no fallible step after the first preference mutation.
        shortcuts.applyPreparedBindings(prepared.shortcutPlan)
        defaults.set(prepared.document.hoverSelection, forKey: SwitcherPreferences.hoverSelectionKey)
        defaults.set(prepared.document.followFocusedWindowWorkspace, forKey: Self.followFocusKey)
        defaults.set(prepared.document.quickSaveLayoutID?.uuidString, forKey: Self.quickSaveKey)
        if let appearance = prepared.document.appearance { defaults.set(appearance, forKey: NativeTheme.appearanceKey) }
        store.applyPreparedConfigurationState(prepared.workspacePlan)
    }

    func writeExport(to url: URL) throws { try exportData().write(to: url, options: .atomic) }
}
