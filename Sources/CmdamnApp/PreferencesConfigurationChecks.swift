import Foundation
import CoreGraphics
import CmdamnCore

extension PreferencesConfigurationService {
    /// Isolated suites only. No real preferences, windows or applications change.
    static func runChecks() throws {
        let sourceSuite = "com.sagarsarkale.cmdamn.config-source.\(UUID().uuidString)"
        let targetSuite = "com.sagarsarkale.cmdamn.config-target.\(UUID().uuidString)"
        let sourceDefaults = UserDefaults(suiteName: sourceSuite)!
        let targetDefaults = UserDefaults(suiteName: targetSuite)!
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceSuite)
            targetDefaults.removePersistentDomain(forName: targetSuite)
        }
        sourceDefaults.set("dark", forKey: NativeTheme.appearanceKey)
        let sourceStore = WorkspaceStore(defaults: sourceDefaults, observeChanges: false)
        let sourceShortcuts = ShortcutPreferences(defaults: sourceDefaults)
        let first = sourceStore.create(name: "Build")!
        let second = sourceStore.create(name: "Research")!
        let rules = sourceStore.create(name: "Messages")!
        let duplicateA = WindowItem(id: 1001, processIdentifier: -1, applicationName: "ConfigEditor", title: "Identical title", lastSeenOrder: 0, sessionIdentifier: "do-not-export", windowNumber: 6001)
        let duplicateB = WindowItem(id: 1002, processIdentifier: -1, applicationName: "ConfigEditor", title: "Identical title", lastSeenOrder: 1, sessionIdentifier: "do-not-export", windowNumber: 6002)
        precondition(sourceStore.move(duplicateA, to: first) && sourceStore.move(duplicateB, to: second))
        sourceStore.assignApp(bundleID: "ConfigChat", to: rules)
        let excluded = WindowItem(id: 1003, processIdentifier: -1, applicationName: "ConfigChat", title: "Project chat", lastSeenOrder: 2, sessionIdentifier: "do-not-export")
        precondition(sourceStore.move(excluded, to: first))
        let remoteProject = try VSCodeProject(kind: .remoteSSH, path: "/srv/project with spaces", sshHost: "contabo")
        precondition(sourceStore.setVSCodeProject(remoteProject, for: second))
        let savedID = sourceStore.saveLayout(name: "Daily setup")!
        sourceDefaults.set(savedID.uuidString, forKey: quickSaveKey)
        sourceDefaults.set(false, forKey: SwitcherPreferences.hoverSelectionKey)
        sourceDefaults.set(false, forKey: followFocusKey)
        precondition(sourceShortcuts.set(ShortcutBinding(keyCode: 105, modifiers: CGEventFlags.maskControl.rawValue), for: .overview) == nil)
        let source = PreferencesConfigurationService(store: sourceStore, shortcuts: sourceShortcuts, defaults: sourceDefaults)
        let data = try source.exportData()
        let text = String(decoding: data, as: UTF8.self)
        for forbidden in ["\"runtimeID\"", "\"processIdentifier\"", "\"sessionIdentifier\"", "\"windowNumber\""] {
            precondition(!text.contains(forbidden), "Portable export must strip \(forbidden)")
        }
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(json["shortcuts"] is [String: Any], "Shortcut commands must be JSON object keys, not alternating enum arrays")
        let targetStore = WorkspaceStore(defaults: targetDefaults, observeChanges: false)
        let targetShortcuts = ShortcutPreferences(defaults: targetDefaults)
        targetDefaults.set("preserve access", forKey: "permission-test-sentinel")
        targetDefaults.set(true, forKey: "onboarding.completed.v1")
        let target = PreferencesConfigurationService(store: targetStore, shortcuts: targetShortcuts, defaults: targetDefaults)
        let initial = NSDictionary(dictionary: targetDefaults.persistentDomain(forName: targetSuite) ?? [:])
        let prepared = try target.previewImport(data)
        precondition(initial.isEqual(to: targetDefaults.persistentDomain(forName: targetSuite) ?? [:]), "Preview must make no preference writes")
        var changes = 0
        targetStore.onChange = { changes += 1 }
        try target.applyImport(prepared)
        precondition(changes == 1, "Import publishes exactly one complete store state")
        precondition(targetStore.groups.count == 3 && targetStore.savedLayouts.count == 1)
        precondition(targetShortcuts.binding(.overview).keyCode == 105, "Recorded function keys must survive JSON roundtrip")
        precondition(ShortcutBinding.parse("Control + Key 105")?.keyCode == 105 && ShortcutBinding.parse("Control + F13")?.keyCode == 105)
        precondition(targetStore.groups[1].vscodeProject?.sshHost == "contabo")
        precondition(targetStore.groups[0].members.contains(where: { $0.title == "Identical title" }) && targetStore.groups[1].members.contains(where: { $0.title == "Identical title" }), "Ambiguous same-app/title hints across workspaces must roundtrip without guessing")
        for group in targetStore.groups + targetStore.savedLayouts.flatMap(\.workspaces) {
            precondition((group.members + group.excludedMembers).allSatisfy { $0.runtimeID == nil && $0.processIdentifier == nil && $0.sessionIdentifier == nil && $0.windowNumber == nil })
        }
        precondition(!targetDefaults.bool(forKey: SwitcherPreferences.hoverSelectionKey) && !targetDefaults.bool(forKey: followFocusKey))
        precondition(targetDefaults.string(forKey: quickSaveKey) == savedID.uuidString)
        precondition(targetDefaults.string(forKey: "permission-test-sentinel") == "preserve access" && targetDefaults.bool(forKey: "onboarding.completed.v1"))
        _ = try target.previewImport(target.exportData())

        precondition(targetDefaults.string(forKey: NativeTheme.appearanceKey) == "dark", "Appearance must roundtrip")
        func rejected(_ label: String, _ edit: (inout [String: Any]) -> Void) throws {
            var edited = json
            edit(&edited)
            let invalid = try JSONSerialization.data(withJSONObject: edited, options: .sortedKeys)
            let before = NSDictionary(dictionary: targetDefaults.persistentDomain(forName: targetSuite) ?? [:])
            let beforeBindings = targetShortcuts.allBindings
            do { _ = try target.previewImport(invalid); preconditionFailure("Invalid configuration accepted: \(label)") }
            catch { /* Expected validation failure. */ }
            precondition(before.isEqual(to: targetDefaults.persistentDomain(forName: targetSuite) ?? [:]) && beforeBindings == targetShortcuts.allBindings && changes == 1, "Rejected \(label) must not mutate any preference or publish")
        }
        func editGroups(_ root: inout [String: Any], _ edit: (inout [[String: Any]]) -> Void) {
            var state = root["workspaceState"] as! [String: Any]
            var groups = state["workspaces"] as! [[String: Any]]
            edit(&groups)
            state["workspaces"] = groups
            root["workspaceState"] = state
        }
        try rejected("unsupported version") { $0["schemaVersion"] = 99 }
        try rejected("duplicate workspace IDs") { root in editGroups(&root) { $0[1]["id"] = $0[0]["id"] } }
        try rejected("duplicate workspace names") { root in editGroups(&root) { $0[1]["name"] = " build " } }
        try rejected("conflicting app rules") { root in editGroups(&root) { groups in groups[0]["appBundleIDs"] = ["ConfigChat"] } }
        try rejected("invalid project path") { root in editGroups(&root) { groups in
            var project = groups[1]["vscodeProject"] as! [String: Any]
            project["path"] = "relative/path"
            groups[1]["vscodeProject"] = project
        } }
        try rejected("invalid key") { root in
            var shortcuts = root["shortcuts"] as! [String: Any]
            var binding = shortcuts["overview"] as! [String: Any]
            binding["key"] = "Key 99999"
            shortcuts["overview"] = binding
            root["shortcuts"] = shortcuts
        }
        try rejected("invalid appearance") { $0["appearance"] = "unknown" }
        try rejected("invalid modifier") { root in
            var shortcuts = root["shortcuts"] as! [String: Any]
            var binding = shortcuts["overview"] as! [String: Any]
            binding["modifiers"] = ["capsLock"]
            shortcuts["overview"] = binding
            root["shortcuts"] = shortcuts
        }
        try rejected("shortcut conflict") { root in
            var shortcuts = root["shortcuts"] as! [String: Any]
            shortcuts["search"] = shortcuts["overview"]
            root["shortcuts"] = shortcuts
        }
        try rejected("unknown shortcut command") { root in
            var shortcuts = root["shortcuts"] as! [String: Any]
            shortcuts["unknownAction"] = shortcuts["overview"]
            root["shortcuts"] = shortcuts
        }
        try rejected("invalid quick-save target") { $0["quickSaveLayoutID"] = UUID().uuidString }
        var legacy = json
        legacy.removeValue(forKey: "appearance")
        let legacyData = try JSONSerialization.data(withJSONObject: legacy)
        try target.applyImport(target.previewImport(legacyData))
        precondition(targetDefaults.string(forKey: NativeTheme.appearanceKey) == "dark", "Older exports must preserve the current appearance preference")
        try checkAtomicShortcutReplacement(targetShortcuts, defaults: targetDefaults, suite: targetSuite)
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("cmdamn-config-check-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: destination) }
        try source.writeExport(to: destination)
        _ = try source.previewImport(Data(contentsOf: destination))
    }

    private static func checkAtomicShortcutReplacement(_ shortcuts: ShortcutPreferences, defaults: UserDefaults, suite: String) throws {
        var proposed = shortcuts.allBindings
        proposed[.overview] = ShortcutBinding.parse("Control + O")!
        proposed[.search] = ShortcutBinding.parse("Control + F")!
        try shortcuts.replaceBindings(proposed)
        let previousOverview = proposed[.overview]
        proposed[.overview] = proposed[.search]
        proposed[.search] = previousOverview
        try shortcuts.replaceBindings(proposed)
        precondition(shortcuts.binding(.overview).title == "Control + F" && shortcuts.binding(.search).title == "Control + O", "Full-map shortcut swaps must validate against the prospective state")
        let before = NSDictionary(dictionary: defaults.persistentDomain(forName: suite) ?? [:])
        let original = shortcuts.allBindings
        for bad in [ShortcutBinding(keyCode: 99999, modifiers: CGEventFlags.maskAlternate.rawValue), ShortcutBinding(keyCode: 49, modifiers: CGEventFlags.maskAlphaShift.rawValue)] {
            var invalid = original
            invalid[.overview] = bad
            do { try shortcuts.replaceBindings(invalid); preconditionFailure("Invalid raw shortcut accepted") }
            catch { /* Expected. */ }
            precondition(shortcuts.allBindings == original && before.isEqual(to: defaults.persistentDomain(forName: suite) ?? [:]), "Invalid replacements must make zero writes")
        }
        shortcuts.reload()
        precondition(shortcuts.allBindings == original, "Reload must immediately reflect persistent shortcuts")
    }
}
