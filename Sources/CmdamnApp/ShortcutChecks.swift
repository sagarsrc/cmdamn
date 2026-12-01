import AppKit

extension ShortcutPreferences {
    static func runChecks() {
        let suite = "com.sagarsarkale.cmdamn.shortcuts.check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = ShortcutPreferences(defaults: defaults)
        let switchBinding = preferences.binding(.switchWorkspace)
        precondition(switchBinding.matches(code: 19, flags: .maskCommand, rightDown: true, leftDown: false, numbers: true))
        precondition(!switchBinding.matches(code: 19, flags: .maskCommand, rightDown: false, leftDown: true, numbers: true), "Left Command-number must pass through")
        precondition(!switchBinding.matches(code: 19, flags: .maskCommand, rightDown: true, leftDown: true, numbers: true), "Both Command keys must not be mistaken for Right Command alone")
        precondition(preferences.binding(.moveWindow).matches(code: 29, flags: [.maskCommand, .maskShift], rightDown: true, leftDown: false, numbers: true))
        precondition(!preferences.binding(.moveWindow).matches(code: 20, flags: [.maskCommand, .maskShift], rightDown: false, leftDown: true, numbers: true), "Screenshot shortcuts must pass through")
        let cycle = preferences.binding(.cycleWorkspaces)
        precondition(cycle.matches(code: 48, flags: [.maskAlternate, .maskShift], rightDown: false, leftDown: false, allowReverse: true))
        precondition(cycle.held(in: [.maskAlternate, .maskShift], rightDown: false))
        precondition(!cycle.held(in: .maskShift, rightDown: false))
        precondition(ShortcutBinding.parse("Right Cmd + Shift + 1") == preferences.binding(.moveWindow))
        precondition(ShortcutBinding.parse("Option + Tab") == cycle)
        precondition(ShortcutBinding.parse("Just Anything") == nil)
        precondition(preferences.set(cycle, for: .search) != nil, "Duplicate shortcut must be rejected")
        precondition(preferences.set(ShortcutBinding.parse("Cmd + Shift + 1")!, for: .switchWorkspace) != nil, "Generic screenshot chord must be rejected")
        precondition(preferences.set(ShortcutBinding.parse("Cmd + Shift + 3")!, for: .search) != nil, "Custom shortcuts must not capture native screenshots")
        precondition(preferences.set(ShortcutBinding.parse("Right Cmd + 2")!, for: .search) != nil, "A number family reserves every number, not only its displayed example")
        precondition(preferences.set(ShortcutBinding.parse("Control + W")!, for: .search) == nil)
        precondition(ShortcutPreferences(defaults: defaults).binding(.search).title == "Control + W", "Custom shortcuts must persist")
        var disabled = cycle; disabled.enabled = false
        precondition(preferences.set(disabled, for: .cycleUncategorized) == nil)
        precondition(!preferences.binding(.cycleUncategorized).matches(code: 48, flags: .maskAlternate, rightDown: false, leftDown: false))
        preferences.reset()
        precondition(preferences.binding(.search) == ShortcutCommand.search.defaultBinding)
        precondition(!preferences.binding(.search).enabled && preferences.binding(.overview).title == "Option + Space")
        runMigrationChecks()
        runWorkspaceCycleMigrationChecks()
    }

    private static func runMigrationChecks() {
        let suite = "com.sagarsarkale.cmdamn.migration.check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let oldSearch = ShortcutBinding.parse("Option + Space")!
        let oldOverview = ShortcutBinding.parse("Option + Shift + Space")!
        let customMove = ShortcutBinding.parse("Control + Shift + 1")!
        let previous: [ShortcutCommand: ShortcutBinding] = [.search: oldSearch, .overview: oldOverview, .moveWindow: customMove]
        defaults.set(try! JSONEncoder().encode(previous), forKey: defaultsKey)
        let migrated = ShortcutPreferences(defaults: defaults)
        precondition(!migrated.binding(.search).enabled, "Old default search must become disabled")
        precondition(migrated.binding(.overview) == ShortcutCommand.overview.defaultBinding)
        precondition(migrated.binding(.moveWindow) == customMove, "Migration must preserve other commands")
        precondition(defaults.bool(forKey: overviewMigrationKey))
        let persisted = ShortcutPreferences(defaults: defaults)
        precondition(!persisted.binding(.search).enabled && persisted.binding(.moveWindow) == customMove)
        // A later explicit edit must survive all future launches.
        precondition(persisted.set(oldOverview, for: .search) == nil)
        precondition(ShortcutPreferences(defaults: defaults).binding(.search) == oldOverview, "Migration must run only once")
        // Custom search/overview alternatives survive the general upgrade.
        defaults.removePersistentDomain(forName: suite)
        let customSearch = ShortcutBinding.parse("Control + W")!
        let customOverview = ShortcutBinding.parse("Control + Space")!
        defaults.set(try! JSONEncoder().encode([ShortcutCommand.search: customSearch, .overview: customOverview, .moveWindow: customMove]), forKey: defaultsKey)
        let custom = ShortcutPreferences(defaults: defaults)
        precondition(custom.binding(.search) == customSearch && custom.binding(.overview) == customOverview)
        // The explicit request updates only this pair atomically, even if customized.
        custom.applyOverviewShortcutRequest()
        precondition(!custom.binding(.search).enabled && custom.binding(.overview) == ShortcutCommand.overview.defaultBinding)
        precondition(custom.binding(.moveWindow) == customMove)
        precondition(ShortcutPreferences(defaults: defaults).binding(.moveWindow) == customMove)
    }
}


extension GlobalShortcutMonitor {
    /// Routes local CGEvent objects only; never installs a tap or posts desktop input.
    static func runRoutingChecks() {
        let suite = "com.sagarsarkale.cmdamn.routing.check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = ShortcutPreferences(defaults: defaults)
        var actions: [ShortcutAction] = []
        let monitor = GlobalShortcutMonitor(preferences: preferences, actionDelivery: { actions.append($0) })
        func route(_ code: CGKeyCode, flags: CGEventFlags, type: CGEventType = .keyDown) -> Bool {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
            event.flags = flags
            return monitor.process(type: type, event: event) == nil
        }
        precondition(route(49, flags: .maskAlternate))
        precondition(actions == [.openOverview], "Option-Space must emit only overview, never search or window cycling")
        actions.removeAll()
        precondition(!route(49, flags: [.maskAlternate, .maskShift]))
        precondition(actions.isEmpty, "The former overview chord must not accidentally become search")
        actions.removeAll()
        precondition(!route(43, flags: .maskCommand), "Command-comma must reach the foreground app")
        precondition(!route(123, flags: .maskCommand) && !route(124, flags: .maskCommand), "Overview sorting keys must reach editors and browsers outside Overview")
        precondition(!route(18, flags: []) && !route(19, flags: []), "Destination numbers must remain ordinary typing outside Overview")
        precondition(route(48, flags: .maskCommand))
        monitor.isPresenting = true
        monitor.capturesTyping = true
        precondition(route(43, flags: .maskCommand), "Held Command-Tab then comma must open Cmdamn Settings")
        precondition(actions.last == .manageWorkspaces, "Settings chord must not become search text")
        let actionCount = actions.count
        _ = route(55, flags: [], type: .flagsChanged)
        precondition(actions.count == actionCount, "Releasing Command after Settings must not commit a window")
        monitor.isPresenting = false
        monitor.capturesTyping = false
        precondition(!route(43, flags: .maskCommand), "Command-comma outside the cycle must still pass through")
        for code: CGKeyCode in [20, 21, 23] {
            precondition(!route(code, flags: [.maskCommand, .maskShift]), "macOS screenshot chords must pass through")
        }
        _ = route(55, flags: .maskCommand, type: .flagsChanged)
        precondition(!route(18, flags: .maskCommand), "Left Command-number must not switch workspaces")
        _ = route(55, flags: [], type: .flagsChanged)
        _ = route(54, flags: .maskCommand, type: .flagsChanged)
        precondition(route(19, flags: .maskCommand))
        precondition(actions.last == .selectWorkspaceNumber(2, continueWindowCycle: false))
        precondition(route(29, flags: [.maskCommand, .maskShift]))
        precondition(actions.last == .moveFocusedWindowToWorkspaceNumber(0))
        _ = route(54, flags: [], type: .flagsChanged)
        precondition(!route(18, flags: [.maskCommand, .maskControl]), "Removed compatibility chord must pass through")
        precondition(route(48, flags: .maskAlternate))
        precondition(actions.last == .cycleWorkspaces(false), "Option-Tab must switch workspaces")
        precondition(route(48, flags: [.maskAlternate, .maskShift]))
        precondition(actions.last == .cycleWorkspaces(true))
        let workspaceCycleActionCount = actions.count
        _ = route(58, flags: [], type: .flagsChanged)
        precondition(actions.count == workspaceCycleActionCount, "Workspace cycling switches immediately, not again on modifier release")
        precondition(!preferences.binding(.cycleUncategorized).enabled)
        precondition(preferences.set(ShortcutBinding.parse("Control + Tab")!, for: .cycleUncategorized) == nil)
        precondition(route(48, flags: .maskControl))
        precondition(actions.last == .cycleUncategorized(false), "Uncategorized cycling remains configurable")
        _ = route(59, flags: [], type: .flagsChanged)
        precondition(actions.last == .uncategorizedModifierReleased)
        precondition(preferences.set(ShortcutBinding.parse("Control + W")!, for: .cycleWindows) == nil)
        precondition(!route(48, flags: .maskCommand), "Changing the active-window chord must release its old binding")
        precondition(route(13, flags: .maskControl))
        precondition(actions.last == .cycleForward)
        _ = route(59, flags: [], type: .flagsChanged)
        precondition(actions.last == .commandReleased, "Custom held modifier must commit the cycle on release")
        preferences.isRecording = true
        precondition(!route(48, flags: .maskAlternate), "Recording shortcuts must pause interception")
    }
}


extension ShortcutPreferences {
    private static func runWorkspaceCycleMigrationChecks() {
        let suite = "com.sagarsarkale.cmdamn.workspace-cycle.check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = ShortcutBinding.parse("Option + Tab")!
        let customMove = ShortcutBinding.parse("Control + Shift + 1")!
        defaults.set(try! JSONEncoder().encode([ShortcutCommand.cycleUncategorized: old, .moveWindow: customMove]), forKey: defaultsKey)
        let migrated = ShortcutPreferences(defaults: defaults)
        precondition(migrated.binding(.cycleWorkspaces) == old && !migrated.binding(.cycleUncategorized).enabled)
        precondition(migrated.binding(.moveWindow) == customMove, "Workspace cycle migration preserves unrelated bindings")
        precondition(defaults.bool(forKey: workspaceCycleMigrationKey))
        precondition(migrated.set(ShortcutBinding.parse("Control + Tab")!, for: .cycleUncategorized) == nil)
        precondition(ShortcutPreferences(defaults: defaults).binding(.cycleUncategorized).title == "Control + Tab", "Migration must not reset later edits")
        defaults.removePersistentDomain(forName: suite)
        let customCycle = ShortcutBinding.parse("Control + W")!
        defaults.set(try! JSONEncoder().encode([ShortcutCommand.cycleUncategorized: customCycle]), forKey: defaultsKey)
        let custom = ShortcutPreferences(defaults: defaults)
        precondition(custom.binding(.cycleUncategorized) == customCycle && custom.binding(.cycleWorkspaces) == old)
        defaults.removePersistentDomain(forName: suite)
        defaults.set(try! JSONEncoder().encode([ShortcutCommand.cycleWindows: old, .cycleUncategorized: ShortcutCommand.cycleUncategorized.defaultBinding]), forKey: defaultsKey)
        let conflict = ShortcutPreferences(defaults: defaults)
        precondition(conflict.binding(.cycleWindows) == old && !conflict.binding(.cycleWorkspaces).enabled, "New workspace default must not steal another customized Option-Tab binding")
    }
}
