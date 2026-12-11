import AppKit
import CmdamnCore

@MainActor
enum WorkspaceCLI {
    /// Call before creating NSApplication or requesting any Accessibility permission.
    static func run(arguments: [String]) -> Bool {
        guard arguments.first == "workspace" else { return false }
        let args = Array(arguments.dropFirst())
        if args.first == "self-check" { selfCheck(); return true }
        guard let command = args.first, command != "help", command != "--help" else { help(); return true }
        let store = WorkspaceStore()
        switch command {
        case "list":
            for group in store.groups {
                let active = group.id == store.activeID ? "*" : " "
                print("\(active) \(group.name)  [\(group.appBundleIDs.count) apps, \(group.members.count) individual windows]  \(group.id)")
            }
        case "create":
            guard args.count >= 2 else { return failure("A workspace name is required.") }
            let name = args[1]
            guard args.count == 2 || (args.count == 4 && args[2] == "--apps") else { return failure("Use create NAME [--apps bundle.id,another.id].") }
            let apps = args.count == 4 ? args[3].split(separator: ",").map(String.init) : []
            guard apps.allSatisfy(validBundleID) else { return failure("Use application bundle identifiers, for example com.apple.Safari.") }
            guard let id = store.create(name: name) else { return failure("Workspace name is empty or already exists.") }
            for app in apps { store.assignApp(bundleID: app, to: id) }
            print("Created \(name)\(apps.isEmpty ? "" : " with \(apps.count) apps").")
        case "add-app", "remove-app":
            guard args.count == 3 else { return failure("Use \(command) NAME BUNDLE_ID.") }
            guard let group = store.group(named: args[1]) else { return failure("Workspace not found: \(args[1]).") }
            guard validBundleID(args[2]) else { return failure("Expected an application bundle identifier.") }
            if command == "add-app" { store.assignApp(bundleID: args[2], to: group.id) }
            else { store.unassignApp(bundleID: args[2], from: group.id) }
            print("Updated \(group.name).")
        case "switch":
            guard args.count == 2 else { return failure("Use switch NAME.") }
            guard let group = store.group(named: args[1]) else { return failure("Workspace not found: \(args[1]).") }
            store.activate(id: group.id)
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.sagarsarkale.cmdamn")
                .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            print("Selected \(group.name).\(running ? " Sent activation to Cmdamn." : " Start Cmdamn.app to bring its windows forward.")")
        case "manage":
            DistributedNotificationCenter.default().postNotificationName(
                WorkspaceStore.manageNotification,
                object: UUID().uuidString,
                userInfo: nil,
                deliverImmediately: true
            )
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            print("Asked the running Cmdamn app to open workspace settings.")
        case "overview":
            DistributedNotificationCenter.default().postNotificationName(
                WorkspaceStore.overviewNotification,
                object: UUID().uuidString,
                userInfo: nil,
                deliverImmediately: true
            )
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            print("Asked the running Cmdamn app to open the workspace overview.")
        default:
            return failure("Unknown workspace command: \(command).")
        }
        return true
    }

    private static func validBundleID(_ value: String) -> Bool {
        value.contains(".") && !value.isEmpty && value.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
    }

    private static func failure(_ message: String) -> Bool {
        FileHandle.standardError.write(Data("cmdamn: \(message)\n".utf8))
        exit(2)
    }

    private static func help() {
        print("""
        cmdamn workspace list
        cmdamn workspace create NAME [--apps com.apple.Safari,com.tinyspeck.slackmacgap]
        cmdamn workspace add-app NAME BUNDLE_ID
        cmdamn workspace remove-app NAME BUNDLE_ID
        cmdamn workspace switch NAME
        cmdamn workspace manage
        cmdamn workspace overview

        Quote workspace names containing spaces. Groups are chosen by you; no app is assigned automatically.
        Create/list/edit work without Accessibility permission. Switching windows requires Cmdamn.app running with access.
        """)
    }

    private static func selfCheck() {
        try! PreferencesConfigurationService.runChecks()
        WorkspaceFocusFollower.runChecks()
        VSCodeProject.runChecks()
        ShortcutPreferences.runChecks()
        GlobalShortcutMonitor.runRoutingChecks()
        SwitcherViewController.runLayoutChecks()
        WorkspacePreviewCache.runChecks()
        OverviewKeyboardState.runChecks()
        WindowLocation.runChecks()
        checkEmptyUncategorizedFallback()
        checkMembershipAfterUncategorizedClose()
        precondition(workspaceNumber(forKeyCode: 18) == 1 &&
                     workspaceNumber(forKeyCode: 25) == 9 &&
                     workspaceNumber(forKeyCode: 29) == 0,
                     "Number-row workspace shortcuts must map 0 through 9")
        let suite = "com.sagarsarkale.cmdamn.check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacyID = UUID()
        let legacy = "[{\"id\":\"\(legacyID)\",\"name\":\"Legacy\",\"members\":[]}]"
        defaults.set(Data(legacy.utf8), forKey: "workspaces.v1")
        let store = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(store.groups.count == 1 && store.groups[0].appBundleIDs.isEmpty && store.groups[0].vscodeProject == nil, "Legacy decoding must default app rules and VS Code launch targets safely")
        let id = store.create(name: "Build")!
        precondition(store.create(name: "build") == nil, "Duplicate names must be rejected")
        store.assignApp(bundleID: "com.apple.Safari", to: id)
        store.assignApp(bundleID: "com.apple.Safari", to: id)
        precondition(store.group(named: "Build")?.appBundleIDs == ["com.apple.Safari"], "App assignment must be idempotent")
        let windows = [
            WindowItem(id: 1, processIdentifier: -1, applicationName: "com.apple.Safari", title: "First", lastSeenOrder: 0),
            WindowItem(id: 2, processIdentifier: -1, applicationName: "com.apple.Safari", title: "Second", lastSeenOrder: 1),
            WindowItem(id: 3, processIdentifier: -1, applicationName: "com.apple.Terminal", title: "Build", lastSeenOrder: 2),
        ]
        precondition(store.windows(in: id, from: windows).map(\.id) == [1, 2], "App membership must cover all windows of only that app")
        store.assign(windows[2], to: id)
        precondition(store.windows(in: id, from: windows).map(\.id) == [1, 2, 3], "Individual membership must combine with app membership")
        let unassigned = WindowItem(id: 4, processIdentifier: -1, applicationName: "com.apple.Notes", title: "Inbox", lastSeenOrder: 3)
        precondition(store.uncategorizedWindows(from: windows + [unassigned]).map(\.id) == [4], "Uncategorized must contain only unowned windows")
        store.activateUncategorized()
        precondition(store.activationOrder.first == WorkspaceStore.uncategorizedActivationValue,
                     "Uncategorized activation must lead the MRU order")
        let restoredUncategorized = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(restoredUncategorized.isUncategorizedActive && restoredUncategorized.activeID == nil, "Uncategorized activation must persist without creating a group")
        store.activate(id: id)
        precondition(!store.isUncategorizedActive && store.activeID == id, "Named activation must leave Uncategorized")
        precondition(store.activationOrder.prefix(2) == [id.uuidString, WorkspaceStore.uncategorizedActivationValue],
                     "The previously active workspace must follow the current workspace in MRU order")
        let restored = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(restored.activeID == id && restored.group(named: "Build")?.appBundleIDs == ["com.apple.Safari"], "Shared persistence failed")
        precondition(restored.activationOrder.prefix(2) == [id.uuidString, WorkspaceStore.uncategorizedActivationValue],
                     "Workspace MRU order must persist")
        restored.unassignApp(bundleID: "com.apple.Safari", from: id)
        precondition(restored.group(named: "Build")?.appBundleIDs.isEmpty == true, "App removal failed")
        precondition(restored.windows(in: id, from: windows).map(\.id) == [3], "Removing an app must retain independent window membership")
        let duplicates = [
            WindowItem(id: 101, processIdentifier: -1, applicationName: "Editor", title: "Untitled", lastSeenOrder: 0, sessionIdentifier: "test-session"),
            WindowItem(id: 102, processIdentifier: -1, applicationName: "Editor", title: "Untitled", lastSeenOrder: 1, sessionIdentifier: "test-session"),
        ]
        let firstGroup = store.saveWorkspace(id: nil, name: "First project", windows: [duplicates[0]], appBundleIDs: [])!
        let secondGroup = store.saveWorkspace(id: nil, name: "Second project", windows: [duplicates[1]], appBundleIDs: [])!
        precondition(store.windows(in: firstGroup, from: duplicates).map(\.id) == [101], "Identical titles must not merge window membership")
        precondition(store.windows(in: secondGroup, from: duplicates).map(\.id) == [102], "Same-app windows must belong independently to different groups")
        store.assign(duplicates[0], to: secondGroup)
        precondition(store.windows(in: secondGroup, from: duplicates).map(\.id) == [102], "A window already owned by another workspace must not be assigned twice")
        store.assignApp(bundleID: "com.apple.Safari", to: secondGroup)
        precondition(store.group(named: "Second project")?.appBundleIDs.isEmpty == true, "An all-window app rule must not overlap another workspace")
        store.assignApp(bundleID: "com.apple.Terminal", to: secondGroup)
        precondition(store.group(named: "Second project")?.appBundleIDs.isEmpty == true, "An all-window app rule must not absorb individually owned windows")
        let renamed = WindowItem(id: 101, processIdentifier: -1, applicationName: "Editor", title: "Saved project", lastSeenOrder: 0, sessionIdentifier: "test-session")
        precondition(store.windows(in: firstGroup, from: [renamed, duplicates[1]]).map(\.id) == [101], "Title change must preserve a live window assignment")
        store.reconcileWindowBindings([renamed, duplicates[1]])
        precondition(store.groups.first(where: { $0.id == firstGroup })?.members.first?.title == "Saved project", "Live title changes must update persisted restore hints")
        let restartedDuplicates = duplicates.map { WindowItem(id: $0.id, processIdentifier: $0.processIdentifier, applicationName: $0.applicationName, title: $0.title, lastSeenOrder: $0.lastSeenOrder, sessionIdentifier: "new-session") }
        precondition(store.windows(in: firstGroup, from: restartedDuplicates).isEmpty, "Ambiguous restart titles must require reassignment instead of selecting the wrong windows")
        precondition(store.saveWorkspace(id: nil, name: "First project", windows: [], appBundleIDs: []) == nil, "Atomic save must reject duplicate names")
        // Regression: a rule-owned editor window used to reappear immediately
        // after removal because only the explicit members array was edited.
        let ruleGroup = store.create(name: "Editor rule")!
        let destination = store.create(name: "Editor destination")!
        let editorWindows = [
            WindowItem(id: 501, processIdentifier: -1, applicationName: "com.microsoft.VSCode", title: "Project A", lastSeenOrder: 0, sessionIdentifier: "editor-session"),
            WindowItem(id: 502, processIdentifier: -1, applicationName: "com.microsoft.VSCode", title: "Project B", lastSeenOrder: 1, sessionIdentifier: "editor-session"),
        ]
        store.assignApp(bundleID: "com.microsoft.VSCode", to: ruleGroup)
        store.unassign(editorWindows[0], from: ruleGroup)
        precondition(store.windows(in: ruleGroup, from: editorWindows).map(\.id) == [502], "Removing a rule-owned window must keep it removed without removing its sibling")
        let restoredRules = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(restoredRules.uncategorizedWindows(from: editorWindows).map(\.id) == [501], "Rule opt-outs must survive persistence")
        let restartedExcludedDuplicates = [
            WindowItem(id: 601, processIdentifier: -1, applicationName: "com.microsoft.VSCode", title: "Project A", lastSeenOrder: 0, sessionIdentifier: "restarted-editor-session"),
            WindowItem(id: 602, processIdentifier: -1, applicationName: "com.microsoft.VSCode", title: "Project A", lastSeenOrder: 1, sessionIdentifier: "restarted-editor-session"),
        ]
        precondition(restoredRules.windows(in: ruleGroup, from: restartedExcludedDuplicates).isEmpty, "Ambiguous restored titles must not bypass a rule opt-out")
        precondition(store.move(editorWindows[1], to: destination), "Moving to a valid workspace must succeed")
        precondition(store.windows(in: ruleGroup, from: editorWindows).isEmpty, "Source rule must not recapture a moved window")
        precondition(store.windows(in: destination, from: editorWindows).map(\.id) == [502], "Move must create exclusive destination ownership")
        _ = store.saveWorkspace(id: ruleGroup, name: "Editor rule", windows: [], appBundleIDs: ["com.microsoft.VSCode"])
        precondition(store.group(named: "Editor rule")!.appBundleIDs == ["com.microsoft.VSCode"], "Editing a rule after a move must preserve the existing rule")
        precondition(store.windows(in: ruleGroup, from: editorWindows).isEmpty, "Editing a rule must preserve individual opt-outs")
        let renamedRemovedWindow = WindowItem(id: 501, processIdentifier: -1, applicationName: "com.microsoft.VSCode", title: "Renamed Project A", lastSeenOrder: 0, sessionIdentifier: "editor-session")
        store.reconcileWindowBindings([renamedRemovedWindow, editorWindows[1]])
        precondition(store.windows(in: ruleGroup, from: [renamedRemovedWindow, editorWindows[1]]).isEmpty, "Renaming an opted-out window must not recapture it")
        precondition(store.move(editorWindows[1], to: nil), "Moving to Uncategorized must succeed")
        precondition(store.uncategorizedWindows(from: editorWindows).count == 2, "Moved windows must stay Uncategorized")
        precondition(!store.move(editorWindows[0], to: UUID()), "Invalid move destination must leave ownership unchanged")
        store.assign(editorWindows[0], to: ruleGroup)
        precondition(store.windows(in: ruleGroup, from: editorWindows).map(\.id) == [501], "Explicit reassign must clear its rule exclusion")
        precondition(store.saveWorkspace(id: ruleGroup, name: "Editor rule", windows: [], appBundleIDs: []) == ruleGroup, "Saving an empty workspace must preserve its identity")
        precondition(store.windows(in: ruleGroup, from: editorWindows).isEmpty, "Saving empty must remove every rule and member")
        let staleGroup = store.saveWorkspace(id: nil, name: "Stale assignment", windows: [editorWindows[0]], appBundleIDs: [])!
        let staleMember = store.group(named: "Stale assignment")!.members[0]
        store.removeUnavailableMember(staleMember, from: staleGroup)
        precondition(store.group(named: "Stale assignment")!.members.isEmpty, "Unavailable assignments must be removable")
        // A sole live generic-title window cannot satisfy two saved windows.
        let ambiguousWindows = duplicates.map { WindowItem(id: $0.id + 1000, processIdentifier: -1, applicationName: "Ambiguous editor", title: "Untitled", lastSeenOrder: 0, sessionIdentifier: "before-restart") }
        let ambiguousFirst = store.saveWorkspace(id: nil, name: "Ambiguous first", windows: [ambiguousWindows[0]], appBundleIDs: [])!
        let ambiguousSecond = store.saveWorkspace(id: nil, name: "Ambiguous second", windows: [ambiguousWindows[1]], appBundleIDs: [])!
        let soleWindow = [WindowItem(id: 900, processIdentifier: -1, applicationName: "Ambiguous editor", title: "Untitled", lastSeenOrder: 0, sessionIdentifier: "after-restart")]
        store.reconcileWindowBindings(soleWindow)
        precondition(store.windows(in: ambiguousFirst, from: soleWindow).isEmpty && store.windows(in: ambiguousSecond, from: soleWindow).isEmpty, "Ambiguous saved assignments must never silently claim the sole remaining live window")
        precondition(store.unavailableMembers(in: ambiguousFirst, from: soleWindow).count == 1, "Ambiguous saved assignments must remain visible for repair")
        checkOverviewMoveTransitions()
        checkWorkspaceResetAndRestore()
        checkSavedWorkspaceLayouts()
        checkVSCodeProjectMetadata()
        checkStableWindowBindings()
        checkFollowingExternalWindowFocus()
        print("Workspace checks passed: migration, ownership, rule removal, atomic moves, overview drop transitions, reset and restore, saved layouts, VS Code project metadata, stable browser identities, external window focus, stale-member cleanup, empty saves, ambiguous restart repair, persistence, active selection.")
    }

    /// Exercises the store transaction used by overview card drops. The window
    /// fixtures deliberately share a title so a move cannot rely on title alone.
    private static func checkOverviewMoveTransitions() {
        let suite = "com.sagarsarkale.cmdamn.check.overview-moves.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore(defaults: defaults, observeChanges: false)
        let first = store.create(name: "Drop target one")!
        let second = store.create(name: "Drop target two")!
        let automatic = store.create(name: "Automatic editor windows")!
        let dragged = WindowItem(id: 701, processIdentifier: -1, applicationName: "OverviewEditor", title: "Untitled", lastSeenOrder: 0, sessionIdentifier: "overview-drop-session")
        let sibling = WindowItem(id: 702, processIdentifier: -1, applicationName: "OverviewEditor", title: "Untitled", lastSeenOrder: 1, sessionIdentifier: "overview-drop-session")
        let windows = [dragged, sibling]
        store.activate(id: first)
        let originalMRU = store.activationOrder
        var changes = 0
        var activations = 0
        store.onActivate = { _ in activations += 1 }
        store.onActivateUncategorized = { activations += 1 }
        store.onChange = {
            changes += 1
            for window in windows {
                let owners = store.groups.filter { group in
                    store.windows(in: group.id, from: windows).contains { $0.id == window.id }
                }
                precondition(owners.count <= 1, "Drop observers must never see duplicate ownership")
            }
        }

        precondition(store.move(dragged, to: first), "Dropping Uncategorized into a workspace must succeed")
        precondition(changes == 1, "A drop must publish exactly one completed transaction")
        precondition(store.windows(in: first, from: windows).map(\.id) == [701], "Drop must include only the dragged duplicate-title window")
        precondition(store.uncategorizedWindows(from: windows).map(\.id) == [702], "A same-title sibling must stay Uncategorized")

        precondition(store.move(dragged, to: second), "Dropping between workspaces must succeed")
        precondition(changes == 2, "Cross-workspace drop must publish once, without an intermediate unassigned state")
        precondition(store.windows(in: first, from: windows).isEmpty, "Cross-workspace drop must empty the source")
        precondition(store.windows(in: second, from: windows).map(\.id) == [701], "Cross-workspace drop must assign the destination exclusively")
        let restored = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(restored.windows(in: first, from: windows).isEmpty && restored.windows(in: second, from: windows).map(\.id) == [701], "The completed drop must persist source removal and destination assignment together")

        let beforeSameDestination = store.groups.first { $0.id == second }!.members
        precondition(store.move(dragged, to: second), "Dropping onto the current workspace must remain accepted")
        precondition(store.groups.first { $0.id == second }!.members == beforeSameDestination, "Repeated drops onto the same workspace must not duplicate membership")
        precondition(store.move(dragged, to: nil), "Dropping a workspace window onto Uncategorized must succeed")
        precondition(store.windows(in: second, from: windows).isEmpty && store.uncategorizedWindows(from: windows).count == 2, "Uncategorized drop must remove named ownership")
        precondition(store.move(dragged, to: nil), "Dropping an Uncategorized window onto Uncategorized must remain accepted")
        precondition(store.groups.allSatisfy { $0.members.isEmpty }, "Repeated Uncategorized drop must not create a saved workspace or member")

        store.assignApp(bundleID: "OverviewEditor", to: automatic)
        precondition(store.move(dragged, to: second), "Dropping a rule-owned window into another workspace must succeed")
        precondition(store.windows(in: automatic, from: windows).map(\.id) == [702], "Rule-owned drop must preserve its sibling and exclude the dragged window")
        precondition(store.windows(in: second, from: windows).map(\.id) == [701], "Rule-owned drop must assign its destination")
        precondition(store.move(dragged, to: nil), "A formerly rule-owned window must be removable into Uncategorized")
        let restoredRule = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(restoredRule.uncategorizedWindows(from: windows).map(\.id) == [701], "Rule-owned removal must persist without recapture")
        precondition(restoredRule.windows(in: automatic, from: windows).map(\.id) == [702], "Persisted rule must continue to include the untouched sibling")

        let dataBeforeInvalidDrop = defaults.data(forKey: "workspaces.v1")
        let changesBeforeInvalidDrop = changes
        precondition(!store.move(sibling, to: UUID()), "A deleted or invalid drop destination must be rejected")
        precondition(defaults.data(forKey: "workspaces.v1") == dataBeforeInvalidDrop && changes == changesBeforeInvalidDrop, "An invalid drop must neither save nor publish a mutation")
        precondition(store.windows(in: automatic, from: windows).map(\.id) == [702], "Rejected drop must preserve original rule ownership")
        precondition(store.activeID == first && !store.isUncategorizedActive && store.activationOrder == originalMRU && activations == 0, "Moving cards must preserve the active workspace and MRU without triggering window activation")
        store.onChange = nil
    }

    private static func checkWorkspaceResetAndRestore() {
        let suite = "com.sagarsarkale.cmdamn.check.reset.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let unrelatedValues: [String: Any] = [
            "customShortcuts.v2": Data("keep-custom-bindings".utf8),
            "shortcutOverviewDefault.v3": true,
            "onboarding.completed.v1": true,
            "hoverSelectionEnabled": false,
            "permission-test-sentinel": "keep-existing-access",
        ]
        for (key, value) in unrelatedValues { defaults.set(value, forKey: key) }
        let store = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(!store.canRestoreLastReset && !store.restoreLastReset(), "A new configuration has no reset to restore")
        precondition(!store.resetAllWorkspaces() && defaults.data(forKey: "workspaceResetBackup.v1") == nil, "Reset on a fresh empty configuration must not manufacture a backup")
        let first = store.create(name: "Retain identity and order")!
        let second = store.create(name: "Retain rules and exclusions")!
        let individual = WindowItem(id: 801, processIdentifier: -1, applicationName: "ResetTerminal", title: "Retain this exact member", lastSeenOrder: 0, sessionIdentifier: "reset-test")
        let excluded = WindowItem(id: 802, processIdentifier: -1, applicationName: "ResetEditor", title: "Retain this exclusion", lastSeenOrder: 1, sessionIdentifier: "reset-test")
        store.assign(individual, to: first)
        store.assignApp(bundleID: "ResetEditor", to: second)
        store.unassign(excluded, from: second)
        let stale = WorkspaceMember(bundleID: "OfflineApp", title: "Unavailable saved window", runtimeID: 803, processIdentifier: -1, sessionIdentifier: "old-session")
        _ = store.saveWorkspace(id: first, name: "Retain identity and order", windows: [individual], appBundleIDs: [], preservedMembers: [stale])
        precondition(store.setVSCodeProject(try! VSCodeProject(kind: .localFolder, path: "/Users/example/reset project"), for: first), "Reset fixture must save its local launch target")
        precondition(store.setVSCodeProject(try! VSCodeProject(kind: .remoteSSH, path: "/srv/reset-project", sshHost: "contabo"), for: second), "Reset fixture must save its SSH launch target")
        store.activateUncategorized()
        store.activate(id: second)
        store.activate(id: first)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let originalGroups = try! encoder.encode(store.groups)
        let originalActiveID = store.activeID
        let originalUncategorized = store.isUncategorizedActive
        let originalOrder = store.activationOrder
        var publications = 0
        var activations = 0
        func observe(_ observed: WorkspaceStore) {
            observed.onActivate = { _ in activations += 1 }
            observed.onActivateUncategorized = { activations += 1 }
            observed.onChange = {
                publications += 1
                let reopened = WorkspaceStore(defaults: defaults, observeChanges: false)
                precondition(try! encoder.encode(reopened.groups) == encoder.encode(observed.groups), "Reset/restore observers must see a fully persisted group transaction")
                precondition(reopened.activeID == observed.activeID && reopened.isUncategorizedActive == observed.isUncategorizedActive && reopened.activationOrder == observed.activationOrder, "Reset/restore observers must see coherent active scope and history")
                precondition(reopened.canRestoreLastReset == observed.canRestoreLastReset, "Reset/restore backup availability must be settled before publishing")
            }
        }
        observe(store)
        precondition(store.resetAllWorkspaces(), "Reset must succeed when named workspaces exist")
        precondition(publications == 1 && activations == 0, "Reset must publish once without activating application windows")
        precondition(store.groups.isEmpty && store.activeID == nil && store.isUncategorizedActive && store.activationOrder == [WorkspaceStore.uncategorizedActivationValue], "Reset must leave only the normalized Uncategorized scope")
        precondition(store.uncategorizedWindows(from: [individual, excluded]).count == 2, "Reset must remove explicit membership and rules from all live windows")
        precondition(store.canRestoreLastReset, "A completed reset must offer restore")
        let backup = defaults.data(forKey: "workspaceResetBackup.v1")!
        precondition(!store.resetAllWorkspaces() && defaults.data(forKey: "workspaceResetBackup.v1") == backup && publications == 1, "Repeated empty reset must preserve the previous backup and publish nothing")
        store.onChange = nil
        let relaunched = WorkspaceStore(defaults: defaults, observeChanges: false)
        observe(relaunched)
        precondition(relaunched.groups.isEmpty && relaunched.canRestoreLastReset && relaunched.isUncategorizedActive, "Reset and its restore backup must survive relaunch")
        let newGroup = relaunched.create(name: "New work must never be overwritten")!
        let publicationsBeforeBlockedRestore = publications
        let groupsBeforeBlockedRestore = try! encoder.encode(relaunched.groups)
        precondition(!relaunched.canRestoreLastReset && !relaunched.restoreLastReset(), "Restore must be blocked over any newly created workspace")
        precondition(try! encoder.encode(relaunched.groups) == groupsBeforeBlockedRestore, "Blocked restore must preserve new work")
        precondition(publications == publicationsBeforeBlockedRestore && defaults.data(forKey: "workspaceResetBackup.v1") == backup, "Blocked restore must neither publish nor consume its backup")
        relaunched.remove(id: newGroup)
        let publicationsBeforeRestore = publications
        precondition(relaunched.restoreLastReset(), "Restore must succeed into an empty organization after relaunch")
        precondition(publications == publicationsBeforeRestore + 1 && activations == 0, "Restore must publish one coherent transaction without window activation")
        precondition(try! encoder.encode(relaunched.groups) == originalGroups, "Restore must preserve exact names, IDs, order, members, unavailable assignments, app rules, and exclusions")
        precondition(relaunched.activeID == originalActiveID && relaunched.isUncategorizedActive == originalUncategorized && relaunched.activationOrder == originalOrder, "Restore must preserve exact active scope and MRU order")
        precondition(!relaunched.canRestoreLastReset && defaults.data(forKey: "workspaceResetBackup.v1") == nil && !relaunched.restoreLastReset(), "Restore must consume its one-level backup")
        let restoredRelaunch = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(try! encoder.encode(restoredRelaunch.groups) == originalGroups, "Restored membership must persist through a second relaunch")
        precondition(restoredRelaunch.activeID == originalActiveID && restoredRelaunch.activationOrder == originalOrder && !restoredRelaunch.canRestoreLastReset, "Restored scope/history and consumed backup must persist")
        for (key, value) in unrelatedValues {
            precondition(NSDictionary(dictionary: [key: defaults.object(forKey: key) as Any]).isEqual(to: [key: value]), "Reset and restore must preserve unrelated shortcut/onboarding/permission settings: \(key)")
        }
        relaunched.onChange = nil
        // Invalid backup data is not a valid restore action and must never
        // erase its data or modify an otherwise empty organization.
        _ = relaunched.resetAllWorkspaces()
        defaults.set(Data("invalid-backup".utf8), forKey: "workspaceResetBackup.v1")
        let emptyData = defaults.data(forKey: "workspaces.v1")
        precondition(!relaunched.canRestoreLastReset && !relaunched.restoreLastReset(), "A corrupt backup must not be presented as restorable")
        precondition(defaults.data(forKey: "workspaces.v1") == emptyData && defaults.data(forKey: "workspaceResetBackup.v1") == Data("invalid-backup".utf8), "Rejected corrupt restore must preserve current state and backup evidence")
    }

    private static func checkSavedWorkspaceLayouts() {
        let suite = "com.sagarsarkale.cmdamn.check.layouts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let shortcutData = Data("retain-custom-shortcuts".utf8)
        defaults.set(shortcutData, forKey: "customShortcuts.v2")
        let store = WorkspaceStore(defaults: defaults, observeChanges: false)
        let first = store.create(name: "Layout project A")!
        let second = store.create(name: "Layout project B")!
        let rule = store.create(name: "Layout automatic windows")!
        let duplicateA = WindowItem(id: 901, processIdentifier: -1, applicationName: "LayoutDuplicate", title: "Untitled", lastSeenOrder: 0, sessionIdentifier: "layout-session")
        let duplicateB = WindowItem(id: 902, processIdentifier: -1, applicationName: "LayoutDuplicate", title: "Untitled", lastSeenOrder: 1, sessionIdentifier: "layout-session")
        let excluded = WindowItem(id: 903, processIdentifier: -1, applicationName: "LayoutAutomatic", title: "Ignored window", lastSeenOrder: 2, sessionIdentifier: "layout-session")
        let ruleSibling = WindowItem(id: 904, processIdentifier: -1, applicationName: "LayoutAutomatic", title: "Included window", lastSeenOrder: 3, sessionIdentifier: "layout-session")
        let unique = WindowItem(id: 905, processIdentifier: -1, applicationName: "LayoutTerminal", title: "Unique project shell", lastSeenOrder: 4, sessionIdentifier: "layout-session")
        let windows = [duplicateA, duplicateB, excluded, ruleSibling, unique]
        let stale = WorkspaceMember(bundleID: "LayoutOffline", title: "Offline hint", runtimeID: 999, processIdentifier: -1, sessionIdentifier: "previous-catalog-session")
        _ = store.saveWorkspace(id: first, name: "Layout project A", windows: [duplicateA, unique], appBundleIDs: [], preservedMembers: [stale])
        store.assign(duplicateB, to: second)
        store.assignApp(bundleID: "LayoutAutomatic", to: rule)
        store.unassign(excluded, from: rule)
        precondition(store.setVSCodeProject(try! VSCodeProject(kind: .localFolder, path: "/Users/example/layout project"), for: first), "Layout fixture must save its local launch target")
        precondition(store.setVSCodeProject(try! VSCodeProject(kind: .remoteSSH, path: "/srv/layout-project", sshHost: "contabo"), for: second), "Layout fixture must save its SSH launch target")
        store.activate(id: second)
        store.activateUncategorized()
        store.activate(id: first)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let originalGroups = try! encoder.encode(store.groups)
        let originalActive = store.activeID
        let originalOrder = store.activationOrder
        var publications = 0
        var activations = 0
        store.onChange = { publications += 1 }
        store.onActivate = { _ in activations += 1 }
        store.onActivateUncategorized = { activations += 1 }
        let saved = store.saveLayout(name: "  Z Daily work  ")!
        precondition(publications == 1 && activations == 0, "Saving a layout must publish once without activating windows")
        precondition(store.savedLayouts.first?.name == "Z Daily work" && store.savedLayouts.first?.workspaceCount == 3, "Saved layout must trim its name and expose its workspace count")
        let savedLayoutData = defaults.data(forKey: "workspaceLayouts.v1")
        precondition(store.saveLayout(name: " \n ") == nil && store.saveLayout(name: "z daily WORK") == nil, "Saved layout names must reject empty or case-insensitive duplicates")
        precondition(publications == 1 && defaults.data(forKey: "workspaceLayouts.v1") == savedLayoutData, "Rejected layout save must not publish or overwrite a named arrangement")
        let alternate = store.saveLayout(name: "A Alternate")!
        precondition(store.savedLayouts.map(\.id) == [alternate, saved], "Saved layouts must have deterministic name order")
        let savedAt = store.savedLayouts.first { $0.id == saved }!.savedAt
        precondition(store.resetAllWorkspaces(), "Saved arrangement must support reset before restoration")
        let resetBackup = defaults.data(forKey: "workspaceResetBackup.v1")
        store.onChange = nil
        let relaunched = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(relaunched.groups.isEmpty && relaunched.savedLayouts.map(\.id) == [alternate, saved], "Named layouts must survive reset and relaunch independently of active organization")
        precondition(relaunched.savedLayouts.first { $0.id == saved }!.savedAt == savedAt, "Saved layout timestamp must persist")
        var restorePublications = 0
        relaunched.onActivate = { _ in activations += 1 }
        relaunched.onActivateUncategorized = { activations += 1 }
        relaunched.onChange = {
            restorePublications += 1
            let persisted = WorkspaceStore(defaults: defaults, observeChanges: false)
            precondition(try! encoder.encode(persisted.groups) == encoder.encode(relaunched.groups), "Layout restore must publish only fully persisted group state")
            precondition(persisted.activeID == relaunched.activeID && persisted.activationOrder == relaunched.activationOrder, "Layout restore must publish coherent active scope/history")
        }
        precondition(relaunched.restoreLayout(id: saved, windows: windows), "Named layout must restore after reset and relaunch")
        precondition(restorePublications == 1 && activations == 0, "Named layout restore must publish once without raising or activating windows")
        precondition(try! encoder.encode(relaunched.groups) == originalGroups, "Named layout restore must preserve exact live assignments, rules, exceptions, and stale hints")
        precondition(relaunched.activeID == originalActive && relaunched.activationOrder == originalOrder && !relaunched.isUncategorizedActive, "Named layout restore must preserve saved active workspace and MRU")
        precondition(relaunched.savedLayouts.map(\.id) == [alternate, saved] && defaults.data(forKey: "workspaceResetBackup.v1") == resetBackup && defaults.data(forKey: "customShortcuts.v2") == shortcutData, "Restoring a layout must preserve named layouts, reset backup, and shortcuts")
        let beforeInvalid = defaults.data(forKey: "workspaces.v1")
        precondition(!relaunched.restoreLayout(id: UUID(), windows: windows) && restorePublications == 1 && defaults.data(forKey: "workspaces.v1") == beforeInvalid, "Unknown layout restoration must not mutate or publish")
        // Closing and reopening windows within a catalog session changes runtime
        // handles. Restore may repair a unique title but must not guess among
        // saved duplicate-title windows, or lose the exact duplicate still live.
        let reopenedDuplicate = WindowItem(id: 912, processIdentifier: -1, applicationName: "LayoutDuplicate", title: "Untitled", lastSeenOrder: 1, sessionIdentifier: "layout-session")
        let reopenedExcluded = WindowItem(id: 913, processIdentifier: -1, applicationName: "LayoutAutomatic", title: "Ignored window", lastSeenOrder: 2, sessionIdentifier: "layout-session")
        let reopenedUnique = WindowItem(id: 915, processIdentifier: -1, applicationName: "LayoutTerminal", title: "Unique project shell", lastSeenOrder: 4, sessionIdentifier: "layout-session")
        let reopenedWindows = [duplicateA, reopenedDuplicate, reopenedExcluded, ruleSibling, reopenedUnique]
        precondition(relaunched.restoreLayout(id: saved, windows: reopenedWindows), "Named layout must support later restoration into a changed live catalog")
        precondition(relaunched.windows(in: first, from: reopenedWindows).map(\.id) == [901, 915], "Restore must retain exact live duplicate identity and repair a uniquely reopened window")
        precondition(relaunched.windows(in: second, from: reopenedWindows).isEmpty, "A closed duplicate-title member must not claim another same-title window")
        precondition(relaunched.windows(in: rule, from: reopenedWindows).map(\.id) == [904], "Negative rule exception must survive reopening within the same session")
        precondition(relaunched.uncategorizedWindows(from: reopenedWindows).map(\.id) == [912, 913], "Ambiguous reopened duplicate and excluded window must stay Uncategorized")
        precondition(relaunched.unavailableMembers(in: first, from: reopenedWindows).contains(stale), "Offline saved members must remain available for later repair")
        precondition(restorePublications == 2 && activations == 0, "Identity repair must be part of one restore transaction without activation")
        let persistedRestoration = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(persistedRestoration.windows(in: first, from: reopenedWindows).map(\.id) == [901, 915], "Repaired named-layout bindings must persist")
        precondition(relaunched.removeSavedLayout(id: alternate) && relaunched.savedLayouts.map(\.id) == [saved], "Removing one saved layout must preserve other layouts")
        let publicationsBeforeInvalidRemove = restorePublications
        precondition(!relaunched.removeSavedLayout(id: alternate) && restorePublications == publicationsBeforeInvalidRemove, "Removing an unknown layout must not publish a mutation")
        precondition(defaults.data(forKey: "workspaceResetBackup.v1") == resetBackup && defaults.data(forKey: "customShortcuts.v2") == shortcutData, "Named-layout removal must preserve reset backup and shortcuts")
        relaunched.onChange = nil
        let other = relaunched.saveLayout(name: "Keep unchanged")!
        let otherBefore = relaunched.savedLayouts.first { $0.id == other }!
        let added = relaunched.create(name: "Added before quick save")!
        let beforeUpdate = defaults.data(forKey: "workspaces.v1")
        let selectedBeforeUpdate = relaunched.activeID
        precondition(relaunched.updateLayout(id: saved), "Quick save must update the chosen named layout")
        precondition(defaults.data(forKey: "workspaces.v1") == beforeUpdate && relaunched.activeID == selectedBeforeUpdate, "Quick save must not change current organization or selection")
        precondition(relaunched.savedLayouts.first { $0.id == saved }!.name == "Z Daily work" && relaunched.savedLayouts.first { $0.id == saved }!.workspaces.contains { $0.id == added }, "Quick save must preserve name and ID while replacing its snapshot")
        precondition(relaunched.savedLayouts.first { $0.id == other }!.savedAt == otherBefore.savedAt && relaunched.savedLayouts.first { $0.id == other }!.name == otherBefore.name, "Quick save must leave other layouts unchanged")
        let libraryBeforeInvalidUpdate = defaults.data(forKey: "workspaceLayouts.v1")
        precondition(!relaunched.updateLayout(id: UUID()) && defaults.data(forKey: "workspaceLayouts.v1") == libraryBeforeInvalidUpdate, "Missing quick-save target must be a no-op")
        let afterQuickSaveRestart = WorkspaceStore(defaults: defaults, observeChanges: false)
        _ = afterQuickSaveRestart.resetAllWorkspaces()
        precondition(afterQuickSaveRestart.restoreLayout(id: saved, windows: reopenedWindows) && afterQuickSaveRestart.groups.contains { $0.id == added }, "Updated layout must survive relaunch and restore the latest arrangement")
    }

    private static func checkVSCodeProjectMetadata() {
        let suite = "com.sagarsarkale.cmdamn.check.vscode-projects.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore(defaults: defaults, observeChanges: false)
        let id = store.create(name: "Project metadata")!
        let firstWindow = WindowItem(id: 1001, processIdentifier: -1, applicationName: "ProjectMetadataEditor", title: "Existing member", lastSeenOrder: 0, sessionIdentifier: "project-metadata-session")
        let secondWindow = WindowItem(id: 1002, processIdentifier: -1, applicationName: "ProjectMetadataEditor", title: "Edited member", lastSeenOrder: 1, sessionIdentifier: "project-metadata-session")
        store.assign(firstWindow, to: id)
        let local = try! VSCodeProject(kind: .localFolder, path: "/Users/example/project with spaces")
        let remote = try! VSCodeProject(kind: .remoteSSH, path: "/srv/project", sshHost: "contabo")
        var publications = 0
        var activations = 0
        store.onChange = { publications += 1 }
        store.onActivate = { _ in activations += 1 }
        store.onActivateUncategorized = { activations += 1 }
        let membersBeforeSetting = store.groups[0].members
        precondition(store.setVSCodeProject(local, for: id), "A valid workspace must accept an optional local launch target")
        precondition(store.groups[0].vscodeProject == local && store.groups[0].members == membersBeforeSetting, "Setting a launch target must preserve current window assignments")
        precondition(publications == 1 && activations == 0, "Saving project metadata must publish once without launching or activating windows")
        precondition(store.setVSCodeProject(local, for: id) && publications == 1, "Saving an unchanged project must be a successful no-op")
        let beforeInvalidWorkspace = defaults.data(forKey: "workspaces.v1")
        precondition(!store.setVSCodeProject(remote, for: UUID()), "Setting a project on an unknown workspace must fail")
        precondition(publications == 1 && defaults.data(forKey: "workspaces.v1") == beforeInvalidWorkspace, "Rejected project update must neither publish nor mutate persisted data")
        precondition(store.saveWorkspace(id: id, name: "Renamed project", windows: [secondWindow], appBundleIDs: []) == id, "Workspace membership/name edit must succeed")
        precondition(store.groups[0].vscodeProject == local && store.windows(in: id, from: [firstWindow, secondWindow]).map(\.id) == [1002], "Editing a workspace must retain its configured launch path")
        let relaunched = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(relaunched.groups[0].vscodeProject == local, "Project metadata must persist across relaunch")
        precondition(store.setVSCodeProject(remote, for: id) && store.groups[0].vscodeProject == remote, "A workspace must support replacing its local launch target with an SSH target")
        let membersBeforeRemoval = store.groups[0].members
        let appsBeforeRemoval = store.groups[0].appBundleIDs
        let exclusionsBeforeRemoval = store.groups[0].excludedMembers
        let activeBeforeRemoval = store.activeID
        let orderBeforeRemoval = store.activationOrder
        precondition(store.setVSCodeProject(nil, for: id), "Clearing an optional VS Code launch target must succeed")
        precondition(store.groups[0].vscodeProject == nil && store.groups[0].members == membersBeforeRemoval && store.groups[0].appBundleIDs == appsBeforeRemoval && store.groups[0].excludedMembers == exclusionsBeforeRemoval, "Removing a launch target must preserve member/rule/exclusion state")
        precondition(store.activeID == activeBeforeRemoval && store.activationOrder == orderBeforeRemoval && activations == 0, "Project metadata changes must not switch workspace, change MRU, or activate windows")
        let removedRelaunch = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(removedRelaunch.groups[0].vscodeProject == nil && removedRelaunch.groups[0].members == membersBeforeRemoval, "Cleared project target and preserved memberships must persist")
        store.onChange = nil
    }

    private static func checkStableWindowBindings() {
        let suite = "com.sagarsarkale.cmdamn.check.stable-window-bindings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore(defaults: defaults, observeChanges: false)
        let source = store.create(name: "Browser source")!
        let destination = store.create(name: "Browser destination")!
        let original = WindowItem(id: 1101, processIdentifier: -100, applicationName: "Ardia fixture", title: "fpai — github.com & 7 Tabs", lastSeenOrder: 0, sessionIdentifier: "old-catalog", windowNumber: 50001)
        store.assign(original, to: source)
        let renamedAfterCatalogRestart = WindowItem(id: 1, processIdentifier: -100, applicationName: "Ardia fixture", title: "fpai — google.com & 5 Tabs", lastSeenOrder: 0, sessionIdentifier: "new-catalog", windowNumber: 50001)
        precondition(store.windows(in: source, from: [renamedAfterCatalogRestart]).map(\.id) == [1], "A surviving native browser window must retain ownership through a Cmdamn restart and tab-title change")
        precondition(store.unavailableMembers(in: source, from: [renamedAfterCatalogRestart]).isEmpty, "A stable native identity must not create an unavailable alias after a title change")
        let unrelatedSameTitle = WindowItem(id: 2, processIdentifier: -100, applicationName: "Ardia fixture", title: original.title, lastSeenOrder: 1, sessionIdentifier: "new-catalog", windowNumber: 50002)
        precondition(store.windows(in: source, from: [unrelatedSameTitle]).isEmpty, "An exact title must not override a different known native window identity")
        precondition(store.move(renamedAfterCatalogRestart, to: destination), "A changed-title browser window must move successfully")
        precondition(store.groups.first { $0.id == source }!.members.isEmpty, "Moving by stable native identity must remove the old source title/session record")
        precondition(store.windows(in: destination, from: [renamedAfterCatalogRestart, unrelatedSameTitle]).map(\.id) == [1], "Moved browser ownership must stay exclusive and identity-based")
        precondition(store.groups.first { $0.id == destination }!.members.first?.title == renamedAfterCatalogRestart.title, "Move must persist the live browser title and catalog identity")
        let staleSameWindow = WorkspaceMember(bundleID: "Ardia fixture", title: original.title, runtimeID: original.id, processIdentifier: original.processIdentifier, sessionIdentifier: original.sessionIdentifier, windowNumber: original.windowNumber)
        _ = store.saveWorkspace(id: destination, name: "Browser destination", windows: [renamedAfterCatalogRestart, renamedAfterCatalogRestart], appBundleIDs: [], preservedMembers: [staleSameWindow])
        precondition(store.groups.first { $0.id == destination }!.members.count == 1, "An editor save must not append duplicate live and preserved records for one native window")
        let sameSessionRenamed = WindowItem(id: 1, processIdentifier: -100, applicationName: "Ardia fixture", title: "fpai — new tab title", lastSeenOrder: 0, sessionIdentifier: "new-catalog", windowNumber: 50001)
        store.reconcileWindowBindings([sameSessionRenamed])
        precondition(store.groups.first { $0.id == destination }!.members.first?.title == sameSessionRenamed.title, "Reconciliation must refresh native-window title hints")
        let restarted = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(restarted.windows(in: destination, from: [sameSessionRenamed]).count == 1 && restarted.unavailableMembers(in: destination, from: [sameSessionRenamed]).isEmpty, "Canonicalized browser membership must persist without stale duplicates")
        let layout = store.saveLayout(name: "Native browser identity")!
        let reopened = WindowItem(id: 3, processIdentifier: -100, applicationName: "Ardia fixture", title: sameSessionRenamed.title, lastSeenOrder: 0, sessionIdentifier: "new-catalog", windowNumber: 50003)
        precondition(store.restoreLayout(id: layout, windows: [reopened]) && store.windows(in: destination, from: [reopened]).map(\.id) == [3], "An explicit layout restore must clear a closed native handle and repair a uniquely reopened same-session title")

        // Historical editor saves could concatenate the same saved record, or
        // distinct old runtime identities sharing one title. Normalize exact
        // duplicates on load while preserving ambiguous historical hints.
        let historicalID = UUID()
        let old = WorkspaceMember(bundleID: "Legacy browser", title: "Unique browser project", runtimeID: 44, processIdentifier: -101, sessionIdentifier: "previous-catalog")
        var oldAlias = old
        oldAlias.runtimeID = 45
        let historical = VirtualWorkspace(id: historicalID, name: "Historical aliases", members: [old, old, oldAlias])
        defaults.set(try! JSONEncoder().encode([historical]), forKey: "workspaces.v1")
        let historicalStore = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(historicalStore.groups[0].members.count == 2, "Loading a legacy group must remove exact duplicate saved identities")
        let live = WindowItem(id: 8, processIdentifier: -101, applicationName: "Legacy browser", title: old.title, lastSeenOrder: 0, sessionIdentifier: "current-catalog", windowNumber: 50004)
        historicalStore.reconcileWindowBindings([live])
        precondition(historicalStore.groups[0].members.count == 2 && historicalStore.windows(in: historicalID, from: [live]).isEmpty, "Distinct historical identities sharing a title must remain unresolved rather than be merged")
        precondition(historicalStore.unavailableMembers(in: historicalID, from: [live]).count == 2, "Ambiguous historical hints must remain available in the background")
        historicalStore.activateUncategorized()
        let orderBeforeEdit = historicalStore.activationOrder
        _ = historicalStore.saveWorkspace(id: historicalID, name: "Renamed historical workspace", windows: [live], appBundleIDs: [])
        precondition(historicalStore.isUncategorizedActive && historicalStore.activeID == nil && historicalStore.activationOrder == orderBeforeEdit, "Editing the sole workspace must preserve active Uncategorized scope and MRU")
        let anotherID = UUID()
        defaults.set(try! JSONEncoder().encode([historical, VirtualWorkspace(id: anotherID, name: "Ambiguous other workspace", members: [old])]), forKey: "workspaces.v1")
        let ambiguous = WorkspaceStore(defaults: defaults, observeChanges: false)
        ambiguous.reconcileWindowBindings([live])
        precondition(ambiguous.windows(in: historicalID, from: [live]).isEmpty && ambiguous.windows(in: anotherID, from: [live]).isEmpty, "Deduplication must not make a cross-workspace generic-title claim seem unambiguous")
    }

    private static func checkEmptyUncategorizedFallback() {
        let suite = "com.sagarsarkale.cmdamn.check.empty-uncategorized.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore(defaults: defaults, observeChanges: false)
        let first = store.create(name: "First")!
        let recent = store.create(name: "Recent")!
        let empty = store.create(name: "Empty")!
        let firstWindow = WindowItem(id: 1301, processIdentifier: -105, applicationName: "Editor", title: "First", lastSeenOrder: 0)
        let recentWindow = WindowItem(id: 1302, processIdentifier: -105, applicationName: "Editor", title: "Recent", lastSeenOrder: 1)
        let unassigned = WindowItem(id: 1303, processIdentifier: -106, applicationName: "Other", title: "Inbox", lastSeenOrder: 2)
        let windows = [firstWindow, recentWindow]
        store.assign(firstWindow, to: first)
        store.assign(recentWindow, to: recent)
        store.activate(id: first)
        store.activate(id: recent)
        store.activate(id: empty)
        store.activateUncategorized()
        let originalOrder = store.activationOrder
        precondition(store.fallbackFromEmptyUncategorized(from: windows + [unassigned]) == nil && store.activationOrder == originalOrder, "Nonempty Uncategorized must retain its scope and MRU")
        precondition(store.fallbackFromEmptyUncategorized(from: []) == nil && store.activationOrder == originalOrder, "No live windows must leave the scope unchanged")
        var activations = 0
        store.onActivate = { _ in activations += 1 }
        precondition(store.fallbackFromEmptyUncategorized(from: windows) == recent, "Empty Uncategorized must fall back by MRU, skipping empty workspaces")
        precondition(store.activeID == recent && !store.isUncategorizedActive && activations == 0, "Fallback must update scope without activating windows before selection")
        let restored = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(restored.activeID == recent && restored.activationOrder.first == recent.uuidString, "Fallback scope and MRU must persist")
        precondition(store.fallbackFromEmptyUncategorized(from: [firstWindow]) == nil && store.activeID == recent, "A named workspace must retain its scope even when empty")
        store.activateUncategorized()
        precondition(store.fallbackFromEmptyUncategorized(from: [firstWindow]) == first, "Closed windows must be skipped when finding the last live workspace")
    }

    private static func checkMembershipAfterUncategorizedClose() {
        let suite = "com.sagarsarkale.cmdamn.check.uncategorized-close.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore(defaults: defaults, observeChanges: false)
        let first = store.create(name: "First")!
        let second = store.create(name: "Second")!
        let session = "uncategorized-close"
        func window(_ id: UInt32, number: UInt32?, title: String = "Untitled") -> WindowItem {
            WindowItem(id: id, processIdentifier: -107, applicationName: "Overlapping editor", title: title,
                lastSeenOrder: Int(id), sessionIdentifier: session, windowNumber: number)
        }
        let assigned = window(1, number: 601)
        let ruleOwned = window(2, number: 602)
        let unassigned = window(3, number: 603)
        store.assignApp(bundleID: assigned.applicationName, to: second)
        store.move(assigned, to: first)
        store.move(unassigned, to: nil)
        store.activateUncategorized()
        let initial = [assigned, ruleOwned, unassigned]
        precondition(store.uncategorizedWindows(from: initial).map(\.id) == [3], "Only the unassigned window must start in Uncategorized")

        // Closing an overlapping window can change a geometry-derived native
        // number. The catalog's session/runtime identity still proves survival.
        let survivor = window(1, number: 604, title: "Saved document")
        let remaining = [survivor, ruleOwned]
        precondition(store.windows(in: first, from: remaining).map(\.id) == [1], "Closing the last Uncategorized window must preserve surviving named membership despite a corrected native number")
        precondition(store.windows(in: second, from: remaining).map(\.id) == [2], "A corrected native number must not erase the survivor's app-rule opt-out")
        precondition(store.uncategorizedWindows(from: remaining).isEmpty, "Assigned survivors must not fall into Uncategorized")
        store.reconcileWindowBindings(remaining)
        precondition(store.fallbackFromEmptyUncategorized(from: remaining) == first, "Empty Uncategorized must recover the recent named workspace without moving its windows")
        let restored = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(restored.windows(in: first, from: remaining).map(\.id) == [1] && restored.windows(in: second, from: remaining).map(\.id) == [2], "Assignments and app-rule exclusions must survive reconciliation and reload after closing Uncategorized")
        let replacement = window(4, number: 604)
        precondition(restored.windows(in: first, from: [replacement]).isEmpty, "A different runtime window must not inherit the closed survivor's assignment")
        precondition(restored.move(survivor, to: second) && restored.groups.first { $0.id == first }!.members.isEmpty, "A later explicit move must remove the original assignment after native-number correction")
    }

    private static func checkFollowingExternalWindowFocus() {
        let suite = "com.sagarsarkale.cmdamn.check.focus-following.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore(defaults: defaults, observeChanges: false)
        let first = store.create(name: "Code project A")!
        let second = store.create(name: "Code project B")!
        let empty = store.create(name: "Empty project")!
        let firstWindow = WindowItem(id: 1201, processIdentifier: -102, applicationName: "Same editor", title: "Project A", lastSeenOrder: 0, sessionIdentifier: "focus-follow-session", windowNumber: 60001)
        let secondWindow = WindowItem(id: 1202, processIdentifier: -102, applicationName: "Same editor", title: "Project B", lastSeenOrder: 1, sessionIdentifier: "focus-follow-session", windowNumber: 60002)
        let unassigned = WindowItem(id: 1203, processIdentifier: -103, applicationName: "External app", title: "Inbox", lastSeenOrder: 2, sessionIdentifier: "focus-follow-session", windowNumber: 60003)
        let windows = [firstWindow, secondWindow, unassigned]
        store.assign(firstWindow, to: first)
        store.assign(secondWindow, to: second)
        store.activate(id: empty)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let originalMembership = try! encoder.encode(store.groups)
        var publications = 0
        var activations = 0
        store.onChange = { publications += 1 }
        store.onActivate = { _ in activations += 1 }
        store.onActivateUncategorized = { activations += 1 }
        precondition(store.followFocusedWindow(firstWindow, from: windows), "A known focused window must select its owning workspace")
        precondition(store.activeID == first && !store.isUncategorizedActive && publications == 1, "Following external focus must publish its new workspace exactly once")
        precondition(store.followFocusedWindow(firstWindow, from: windows) && publications == 1, "Following an already-current focused window must not republish or change history")
        precondition(store.followFocusedWindow(secondWindow, from: windows) && store.activeID == second && publications == 2, "Focus changes between two windows of the same app must follow their individual workspaces")
        precondition(store.activationOrder.prefix(2) == [second.uuidString, first.uuidString], "Confirmed external workspace changes must maintain MRU")
        precondition(store.followFocusedWindow(unassigned, from: windows) && store.isUncategorizedActive && store.activeID == nil && publications == 3, "A known unassigned focused window must follow Uncategorized")
        precondition(activations == 0 && (try! encoder.encode(store.groups)) == originalMembership, "Following focus must never raise/activate windows or alter saved membership")
        let persisted = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(persisted.isUncategorizedActive && persisted.activationOrder.first == WorkspaceStore.uncategorizedActivationValue, "Followed active scope and MRU must persist")
        let unknown = WindowItem(id: 9999, processIdentifier: -104, applicationName: "Unknown transient", title: "Popup", lastSeenOrder: 0, sessionIdentifier: "focus-follow-session")
        let beforeUnknown = defaults.data(forKey: "workspaces.v1")
        precondition(!store.followFocusedWindow(unknown, from: windows) && publications == 3 && defaults.data(forKey: "workspaces.v1") == beforeUnknown, "Unknown or stale focused windows must not mutate workspace state")
        store.onChange = nil
        var ambiguousGroups = store.groups
        let firstMember = ambiguousGroups.first { $0.id == first }!.members[0]
        let secondIndex = ambiguousGroups.firstIndex { $0.id == second }!
        ambiguousGroups[secondIndex].members.append(firstMember)
        defaults.set(try! JSONEncoder().encode(ambiguousGroups), forKey: "workspaces.v1")
        let ambiguousStore = WorkspaceStore(defaults: defaults, observeChanges: false)
        let previousActive = ambiguousStore.activeID
        let previousUncategorized = ambiguousStore.isUncategorizedActive
        let previousOrder = ambiguousStore.activationOrder
        precondition(!ambiguousStore.followFocusedWindow(firstWindow, from: windows), "Ambiguous multi-owner focus must not pick a workspace by list order")
        precondition(ambiguousStore.activeID == previousActive && ambiguousStore.isUncategorizedActive == previousUncategorized && ambiguousStore.activationOrder == previousOrder, "Rejected ambiguous focus must preserve active scope and MRU")
    }

}
