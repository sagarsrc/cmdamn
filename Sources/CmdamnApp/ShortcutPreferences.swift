import Foundation
import CoreGraphics

final class ShortcutPreferences: @unchecked Sendable {
    static let shared = ShortcutPreferences()
    static let defaultsKey = "customShortcuts.v2"
    static let overviewMigrationKey = "shortcutOverviewDefault.v3"
    static let moveGestureMigrationKey = "shortcutMoveGestureDefault.v6"
    static let workspaceCycleMigrationKey = "shortcutWorkspaceCycleDefault.v4"
    static let unifiedSwitcherMigrationKey = "shortcutUnifiedSwitcherDefault.v7"
    var isRecording = false
    private let defaults: UserDefaults
    private var bindings: [ShortcutCommand: ShortcutBinding]
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        bindings = defaults.data(forKey: Self.defaultsKey).flatMap { try? JSONDecoder().decode([ShortcutCommand: ShortcutBinding].self, from: $0) } ?? [:]
        migrateOverviewDefaultIfNeeded()
        migrateWorkspaceCycleDefaultIfNeeded()
        migrateMoveGestureDefaultIfNeeded()
        migrateUnifiedSwitcherDefaultIfNeeded()
    }
    func binding(_ command: ShortcutCommand) -> ShortcutBinding { bindings[command] ?? command.defaultBinding }
    var allBindings: [ShortcutCommand: ShortcutBinding] {
        Dictionary(uniqueKeysWithValues: ShortcutCommand.allCases.map { ($0, binding($0)) })
    }

    static func validationError(_ binding: ShortcutBinding, for command: ShortcutCommand,
                                among bindings: [ShortcutCommand: ShortcutBinding]) -> String? {
        guard (0...127).contains(binding.keyCode) else { return "Unsupported shortcut key code \(binding.keyCode)." }
        guard binding.flags.intersection(ShortcutBinding.modifierMask).rawValue == binding.modifiers else { return "Unsupported shortcut modifiers." }
        guard !binding.rightCommand || binding.flags.contains(.maskCommand) else { return "Right Command requires the Command modifier." }
        guard !binding.rightOption || binding.flags.contains(.maskAlternate) else { return "Right Option requires the Option modifier." }
        if binding.gesture != nil {
            guard command == .moveWindow, binding.modifiers == 0, !binding.rightCommand,
                  !binding.rightOption, workspaceNumber(forKeyCode: binding.keyCode) != nil else {
                return "Double-tap Right Command is only supported for moving windows, without additional modifiers."
            }
            return nil
        }
        if binding.enabled {
            if command.isCycle, binding.flags.contains(.maskShift) { return "Shift is reserved for reversing this cycle. Record without Shift." }
            guard !binding.flags.isEmpty else { return "Include Command, Option, or Control." }
            guard !binding.flags.subtracting(.maskShift).isEmpty else { return "Shift alone cannot be a global shortcut." }
            if command.isNumberFamily, workspaceNumber(forKeyCode: binding.keyCode) == nil { return "Use a number key with the modifiers for this action." }
            if !binding.rightCommand, binding.flags == CGEventFlags([.maskCommand, .maskShift]), (command.isNumberFamily || [20, 21, 23].contains(binding.keyCode)) { return "Use Right Cmd for this shortcut to preserve macOS screenshots." }
            if command != .cycleWindows, binding.keyCode == 48, binding.flags == .maskCommand { return "Command-Tab is reserved for the window and workspace switcher." }
            for other in ShortcutCommand.allCases where other != command {
                let candidate = bindings[other] ?? other.defaultBinding
                guard candidate.enabled, candidate.gesture == nil else { continue }
                let sameKey = (command.isNumberFamily && workspaceNumber(forKeyCode: candidate.keyCode) != nil) || (other.isNumberFamily && workspaceNumber(forKeyCode: binding.keyCode) != nil) || candidate.keyCode == binding.keyCode
                let flagsOverlap = candidate.flags == binding.flags || ((command.isCycle || other.isCycle) && candidate.flags.subtracting(.maskShift) == binding.flags.subtracting(.maskShift))
                // Ordinary Command also captures Right Command; those overlap.
                if sameKey && flagsOverlap { return "Already used by \(other.title.lowercased()). Choose another shortcut." }
            }
        }
        return nil
    }

    static func validateBindings(_ bindings: [ShortcutCommand: ShortcutBinding]) throws {
        for command in ShortcutCommand.allCases {
            let binding = bindings[command] ?? command.defaultBinding
            if let error = validationError(binding, for: command, among: bindings) {
                throw PreferencesConfigurationError.invalid("\(command.title): \(error)")
            }
        }
    }

    @discardableResult func set(_ binding: ShortcutBinding, for command: ShortcutCommand) -> String? {
        if let error = Self.validationError(binding, for: command, among: allBindings) { return error }
        bindings[command] = binding
        persist()
        return nil
    }

    struct PreparedBindings {
        fileprivate let bindings: [ShortcutCommand: ShortcutBinding]
        fileprivate let data: Data
    }

    /// Validate and encode the complete prospective map before any mutation.
    static func prepareBindings(_ proposed: [ShortcutCommand: ShortcutBinding]) throws -> PreparedBindings {
        try validateBindings(proposed)
        let bindings = Dictionary(uniqueKeysWithValues: ShortcutCommand.allCases.map { ($0, proposed[$0] ?? $0.defaultBinding) })
        return PreparedBindings(bindings: bindings, data: try JSONEncoder().encode(bindings))
    }

    func applyPreparedBindings(_ prepared: PreparedBindings) {
        bindings = prepared.bindings
        defaults.set(prepared.data, forKey: Self.defaultsKey)
        defaults.set(true, forKey: Self.overviewMigrationKey)
        defaults.set(true, forKey: Self.workspaceCycleMigrationKey)
        defaults.set(true, forKey: Self.moveGestureMigrationKey)
        defaults.set(true, forKey: Self.unifiedSwitcherMigrationKey)
    }

    func replaceBindings(_ proposed: [ShortcutCommand: ShortcutBinding]) throws {
        applyPreparedBindings(try Self.prepareBindings(proposed))
    }

    func reload() {
        bindings = defaults.data(forKey: Self.defaultsKey).flatMap { try? JSONDecoder().decode([ShortcutCommand: ShortcutBinding].self, from: $0) } ?? [:]
    }
    func reset() { bindings = [:]; defaults.removeObject(forKey: Self.defaultsKey) }

    private func persist() {
        if let data = try? JSONEncoder().encode(bindings) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    private func migrateUnifiedSwitcherDefaultIfNeeded() {
        guard !defaults.bool(forKey: Self.unifiedSwitcherMigrationKey) else { return }
        let previous = ShortcutBinding(keyCode: 48, modifiers: CGEventFlags.maskAlternate.rawValue)
        if bindings[.cycleWorkspaces] == nil || bindings[.cycleWorkspaces] == previous {
            bindings[.cycleWorkspaces] = ShortcutCommand.cycleWorkspaces.defaultBinding
            persist()
        }
        defaults.set(true, forKey: Self.unifiedSwitcherMigrationKey)
    }

    /// Upgrade the old defaults once. Custom bindings and all unrelated commands
    /// survive. Once migrated, later user edits are never reset on relaunch.
    private func migrateOverviewDefaultIfNeeded() {
        guard !defaults.bool(forKey: Self.overviewMigrationKey) else { return }
        let previousSearch = ShortcutBinding(keyCode: 49, modifiers: CGEventFlags.maskAlternate.rawValue)
        let previousOverview = ShortcutBinding(keyCode: 49, modifiers: CGEventFlags([.maskAlternate, .maskShift]).rawValue)
        if bindings[.search] == nil || bindings[.search] == previousSearch {
            bindings[.search] = ShortcutCommand.search.defaultBinding
        }
        if bindings[.overview] == nil || bindings[.overview] == previousOverview {
            bindings[.overview] = ShortcutCommand.overview.defaultBinding
        }
        persist()
        defaults.set(true, forKey: Self.overviewMigrationKey)
    }

    /// Restore Option-Tab workspace switching once while retaining deliberate
    /// custom alternatives. A custom owner of Option-Tab takes priority over a
    /// new default, so an upgrade never steals an existing user shortcut.
    private func migrateWorkspaceCycleDefaultIfNeeded() {
        guard !defaults.bool(forKey: Self.workspaceCycleMigrationKey) else { return }
        let previous = ShortcutBinding(keyCode: 48, modifiers: CGEventFlags.maskAlternate.rawValue)
        if bindings[.cycleUncategorized] == nil || bindings[.cycleUncategorized] == previous {
            bindings[.cycleUncategorized] = ShortcutCommand.cycleUncategorized.defaultBinding
        }
        if bindings[.cycleWorkspaces] == nil {
            var proposed = ShortcutCommand.cycleWorkspaces.defaultBinding
            let conflict = ShortcutCommand.allCases.contains { command in
                guard command != .cycleWorkspaces else { return false }
                let existing = binding(command)
                return existing.enabled && existing.keyCode == proposed.keyCode
                    && existing.flags.subtracting(.maskShift) == proposed.flags
            }
            if conflict { proposed.enabled = false }
            bindings[.cycleWorkspaces] = proposed
        }
        persist()
        defaults.set(true, forKey: Self.workspaceCycleMigrationKey)
    }

    /// Replace either shipped move chord once; keep disabled and custom bindings.
    private func migrateMoveGestureDefaultIfNeeded() {
        guard !defaults.bool(forKey: Self.moveGestureMigrationKey) else { return }
        let previousShift = ShortcutBinding(keyCode: 18, modifiers: CGEventFlags([.maskCommand, .maskShift]).rawValue, rightCommand: true)
        let previousOption = ShortcutBinding(keyCode: 18, modifiers: CGEventFlags([.maskCommand, .maskAlternate]).rawValue, rightCommand: true, rightOption: true)
        if bindings[.moveWindow] == nil || bindings[.moveWindow] == previousShift || bindings[.moveWindow] == previousOption {
            bindings[.moveWindow] = ShortcutCommand.moveWindow.defaultBinding
            persist()
        }
        defaults.set(true, forKey: Self.moveGestureMigrationKey)
    }

    /// An explicit user request can update these two commands together, without
    /// resetting workspace/window shortcuts or creating a transient conflict.
    func applyOverviewShortcutRequest() {
        bindings[.search] = ShortcutCommand.search.defaultBinding
        bindings[.overview] = ShortcutCommand.overview.defaultBinding
        persist()
        defaults.set(true, forKey: Self.overviewMigrationKey)
    }
}
