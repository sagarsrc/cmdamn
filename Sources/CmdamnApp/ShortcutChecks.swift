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
        precondition(!preferences.binding(.moveWindow).matches(code: 29, flags: [], rightDown: false, leftDown: false, numbers: true), "Gesture bindings must never capture ordinary numbers as a chord")
        precondition(!preferences.binding(.moveWindow).matches(code: 20, flags: [.maskCommand, .maskShift], rightDown: false, leftDown: true, numbers: true), "Screenshot shortcuts must pass through")
        var cycle = preferences.binding(.cycleWorkspaces)
        precondition(!cycle.enabled, "Workspace navigation is part of Command-Tab by default")
        cycle.enabled = true
        precondition(cycle.matches(code: 48, flags: [.maskAlternate, .maskShift], rightDown: false, leftDown: false, allowReverse: true))
        precondition(cycle.held(in: [.maskAlternate, .maskShift], rightDown: false))
        precondition(!cycle.held(in: .maskShift, rightDown: false))
        precondition(ShortcutBinding.parse("Double-tap Right Cmd, then 1–9 / 0") == preferences.binding(.moveWindow))
        precondition(ShortcutBinding.parse("Option + Tab") == cycle)
        precondition(ShortcutBinding.parse("Just Anything") == nil)
        precondition(preferences.set(cycle, for: .cycleWorkspaces) == nil)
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
        runMoveWindowMigrationChecks()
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
        precondition(route(124, flags: .maskCommand) && actions.last == .cycleWorkspaces(false), "Right previews the next workspace immediately")
        precondition(route(123, flags: .maskCommand) && actions.last == .cycleWorkspaces(true), "Left previews the previous workspace immediately")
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
        precondition(preferences.set(ShortcutBinding.parse("Right Option + Right Cmd + 1")!, for: .moveWindow) == nil)
        _ = route(54, flags: .maskCommand, type: .flagsChanged)
        precondition(route(19, flags: .maskCommand))
        precondition(actions.last == .selectWorkspaceNumber(2, continueWindowCycle: false))
        precondition(!route(29, flags: [.maskCommand, .maskAlternate]), "Move requires physical Right Option")
        _ = route(58, flags: [.maskCommand, .maskAlternate], type: .flagsChanged)
        precondition(!route(29, flags: [.maskCommand, .maskAlternate]), "Left Option must pass through")
        _ = route(61, flags: [.maskCommand, .maskAlternate], type: .flagsChanged)
        precondition(!route(29, flags: [.maskCommand, .maskAlternate]), "Both Option keys must pass through")
        _ = route(58, flags: [.maskCommand, .maskAlternate], type: .flagsChanged)
        for (code, number): (CGKeyCode, Int) in [(18, 1), (19, 2), (20, 3), (21, 4), (23, 5), (22, 6), (26, 7), (28, 8), (25, 9), (29, 0)] {
            precondition(route(code, flags: [.maskCommand, .maskAlternate]))
            precondition(actions.last == .moveFocusedWindowToWorkspaceNumber(number))
        }
        _ = route(55, flags: [.maskCommand, .maskAlternate], type: .flagsChanged)
        precondition(!route(18, flags: [.maskCommand, .maskAlternate]), "Both Command keys must pass through")
        _ = route(55, flags: [.maskCommand, .maskAlternate], type: .flagsChanged)
        precondition(actions.last == .moveFocusedWindowToWorkspaceNumber(0))
        _ = route(54, flags: [], type: .flagsChanged)
        _ = route(61, flags: [], type: .flagsChanged)
        precondition(!route(18, flags: [.maskCommand, .maskControl]), "Removed compatibility chord must pass through")
        monitor.endPresentation()
        precondition(!route(48, flags: .maskAlternate), "Option-Tab is disabled by default")
        precondition(route(48, flags: .maskCommand) && actions.last == .cycleForward)
        monitor.isPresenting = true
        monitor.allowsWorkspaceNavigation = true
        monitor.capturesTyping = true
        precondition(route(123, flags: .maskCommand) && actions.last == .cycleWorkspaces(true), "Left previews the previous workspace")
        precondition(route(124, flags: .maskCommand) && actions.last == .cycleWorkspaces(false), "Right previews the next workspace")
        precondition(route(125, flags: .maskCommand) && actions.last == .move(1), "Down selects the next window")
        precondition(route(126, flags: .maskCommand) && actions.last == .move(-1), "Up selects the previous window")
        precondition(route(48, flags: [.maskCommand, .maskShift]) && actions.last == .cycleBackward, "Shift-Tab reverses windows")
        let textEvent = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)!
        textEvent.flags = .maskCommand
        textEvent.keyboardSetUnicodeString(stringLength: 1, unicodeString: [97])
        precondition(monitor.process(type: .keyDown, event: textEvent) == nil && actions.last == .typeText("a"), "Held Command still permits type-to-search")
        precondition(route(51, flags: .maskCommand) && actions.last == .deleteCharacter)
        _ = route(55, flags: [], type: .flagsChanged)
        precondition(actions.last == .commandReleased, "Release commits the unified selection")
        monitor.endPresentation()
        precondition(route(48, flags: .maskCommand))
        monitor.isPresenting = true
        monitor.allowsWorkspaceNavigation = true
        precondition(route(53, flags: .maskCommand) && actions.last == .cancel)
        let cancelled = actions.count
        _ = route(55, flags: [], type: .flagsChanged)
        precondition(actions.count == cancelled, "Escape followed by release must not switch")
        precondition(route(48, flags: .maskCommand))
        monitor.isPresenting = true
        precondition(route(36, flags: .maskCommand) && actions.last == .commit)
        let committed = actions.count
        _ = route(55, flags: [], type: .flagsChanged)
        precondition(actions.count == committed, "Return followed by release must not open twice")
        for _ in 0..<50 {
            precondition(route(48, flags: .maskCommand))
            let previous = monitor.generation
            precondition(monitor.isPresenting && monitor.capturesTyping && monitor.allowsWorkspaceNavigation,
                         "A held cycle captures arrows and typing before any UI callback runs")
            _ = route(55, flags: [], type: .flagsChanged)
            precondition(!monitor.isPresenting && actions.last == .commandReleased,
                         "Release stops capture immediately, even if the UI is busy")
            precondition(route(48, flags: .maskCommand))
            monitor.endPresentation(ifGeneration: previous)
            precondition(monitor.isPresenting && monitor.hasActiveCycle,
                         "Delayed cleanup from a previous rapid switch cannot cancel the new held gesture")
            precondition(route(124, flags: .maskCommand) && actions.last == .cycleWorkspaces(false))
            _ = route(55, flags: [], type: .flagsChanged)
            precondition(actions.last == .commandReleased)
        }
        precondition(preferences.set(ShortcutBinding.parse("Control + Tab")!, for: .cycleWorkspaces) == nil)
        precondition(route(48, flags: .maskControl))
        let customCycleCount = actions.count
        _ = route(56, flags: [.maskControl, .maskShift], type: .flagsChanged)
        _ = route(56, flags: .maskControl, type: .flagsChanged)
        precondition(actions.count == customCycleCount, "Shift does not commit a custom workspace shortcut")
        _ = route(59, flags: [], type: .flagsChanged)
        precondition(actions.last == .workspaceModifierReleased)
        monitor.endPresentation()
        precondition(preferences.set(ShortcutCommand.cycleWorkspaces.defaultBinding, for: .cycleWorkspaces) == nil)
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
        runMoveGestureRoutingChecks()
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
        precondition(migrated.binding(.cycleWorkspaces) == ShortcutCommand.cycleWorkspaces.defaultBinding && !migrated.binding(.cycleUncategorized).enabled)
        precondition(migrated.binding(.moveWindow) == customMove, "Workspace cycle migration preserves unrelated bindings")
        precondition(defaults.bool(forKey: workspaceCycleMigrationKey))
        precondition(migrated.set(ShortcutBinding.parse("Control + Tab")!, for: .cycleUncategorized) == nil)
        precondition(ShortcutPreferences(defaults: defaults).binding(.cycleUncategorized).title == "Control + Tab", "Migration must not reset later edits")
        defaults.removePersistentDomain(forName: suite)
        let customCycle = ShortcutBinding.parse("Control + W")!
        defaults.set(try! JSONEncoder().encode([ShortcutCommand.cycleUncategorized: customCycle]), forKey: defaultsKey)
        let custom = ShortcutPreferences(defaults: defaults)
        precondition(custom.binding(.cycleUncategorized) == customCycle && custom.binding(.cycleWorkspaces) == ShortcutCommand.cycleWorkspaces.defaultBinding)
        defaults.removePersistentDomain(forName: suite)
        defaults.set(try! JSONEncoder().encode([ShortcutCommand.cycleWindows: old, .cycleUncategorized: ShortcutCommand.cycleUncategorized.defaultBinding]), forKey: defaultsKey)
        let conflict = ShortcutPreferences(defaults: defaults)
        precondition(conflict.binding(.cycleWindows) == old && !conflict.binding(.cycleWorkspaces).enabled, "New workspace default must not steal another customized Option-Tab binding")
        defaults.removePersistentDomain(forName: suite)
        defaults.set(true, forKey: workspaceCycleMigrationKey)
        defaults.set(try! JSONEncoder().encode([ShortcutCommand.cycleWorkspaces: old]), forKey: defaultsKey)
        let unified = ShortcutPreferences(defaults: defaults)
        precondition(!unified.binding(.cycleWorkspaces).enabled && defaults.bool(forKey: unifiedSwitcherMigrationKey),
                     "The shipped Option-Tab default must migrate to the unified switcher once")
        let customWorkspaceCycle = ShortcutBinding.parse("Control + Tab")!
        precondition(unified.set(customWorkspaceCycle, for: .cycleWorkspaces) == nil)
        precondition(ShortcutPreferences(defaults: defaults).binding(.cycleWorkspaces) == customWorkspaceCycle,
                     "Explicit custom workspace shortcuts must survive relaunch")
        precondition(unified.set(old, for: .cycleWorkspaces) == nil)
        precondition(ShortcutPreferences(defaults: defaults).binding(.cycleWorkspaces) == old,
                     "An explicitly re-enabled Option-Tab must survive relaunch")
    }
}

extension ShortcutPreferences {
    private static func runMoveWindowMigrationChecks() {
        let suite = "com.sagarsarkale.cmdamn.move-window.check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        // Decode the pre-upgrade format, which has no rightOption property.
        let oldJSON = Data(#"{"keyCode":18,"modifiers":1179648,"rightCommand":true,"enabled":true}"#.utf8)
        let previous = try! JSONDecoder().decode(ShortcutBinding.self, from: oldJSON)
        precondition(previous == ShortcutBinding.parse("Right Cmd + Shift + 1")!)
        defaults.set(try! JSONEncoder().encode([ShortcutCommand.moveWindow: previous]), forKey: defaultsKey)
        let migrated = ShortcutPreferences(defaults: defaults)
        precondition(migrated.binding(.moveWindow) == ShortcutCommand.moveWindow.defaultBinding)
        precondition(migrated.set(previous, for: .moveWindow) == nil)
        precondition(ShortcutPreferences(defaults: defaults).binding(.moveWindow) == previous, "Later edits survive relaunch")
        let portable = try! PortableShortcutBinding(ShortcutCommand.moveWindow.defaultBinding)
        let restored = try! JSONDecoder().decode(PortableShortcutBinding.self, from: JSONEncoder().encode(portable)).binding()
        precondition(restored == ShortcutCommand.moveWindow.defaultBinding, "Export/import retains the move gesture")
        defaults.removePersistentDomain(forName: suite)
        let oldOption = ShortcutBinding.parse("Right Option + Right Cmd + 1")!
        defaults.set(try! JSONEncoder().encode([ShortcutCommand.moveWindow: oldOption]), forKey: defaultsKey)
        precondition(ShortcutPreferences(defaults: defaults).binding(.moveWindow) == ShortcutCommand.moveWindow.defaultBinding)
        defaults.removePersistentDomain(forName: suite)
        var disabled = oldOption; disabled.enabled = false
        defaults.set(try! JSONEncoder().encode([ShortcutCommand.moveWindow: disabled]), forKey: defaultsKey)
        precondition(ShortcutPreferences(defaults: defaults).binding(.moveWindow) == disabled, "Upgrade preserves disabled bindings")
        defaults.removePersistentDomain(forName: suite)
        let custom = ShortcutBinding.parse("Control + Shift + 1")!
        defaults.set(try! JSONEncoder().encode([ShortcutCommand.moveWindow: custom]), forKey: defaultsKey)
        precondition(ShortcutPreferences(defaults: defaults).binding(.moveWindow) == custom)
        defaults.removePersistentDomain(forName: suite)
        let conflict = ShortcutBinding.parse("Option + Cmd + 2")!
        defaults.set(try! JSONEncoder().encode([ShortcutCommand.search: conflict, .moveWindow: previous]), forKey: defaultsKey)
        let preserved = ShortcutPreferences(defaults: defaults)
        precondition(preserved.binding(.search) == conflict && preserved.binding(.moveWindow) == ShortcutCommand.moveWindow.defaultBinding, "Gesture upgrade frees the old chord and preserves app shortcuts")
    }
}

extension GlobalShortcutMonitor {
    private static func runMoveGestureRoutingChecks() {
        let suite = "com.sagarsarkale.cmdamn.move-gesture.check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = ShortcutPreferences(defaults: defaults)
        var actions: [ShortcutAction] = []
        let monitor = GlobalShortcutMonitor(preferences: preferences, actionDelivery: { actions.append($0) })
        var time = 10.0
        @discardableResult
        func route(_ code: CGKeyCode, _ flags: CGEventFlags = [], _ type: CGEventType = .keyDown, advance: Double = 0.05) -> Bool {
            time += advance
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: type != .keyUp)!
            event.flags = flags
            event.timestamp = UInt64(time * 1_000_000_000)
            return monitor.process(type: type, event: event) == nil
        }
        func tap(_ code: CGKeyCode = 54) {
            route(code, .maskCommand, .flagsChanged)
            route(code, [], .flagsChanged)
        }
        func arm() { tap(); tap() }
        for (code, number): (CGKeyCode, Int) in [(18, 1), (19, 2), (20, 3), (21, 4), (23, 5), (22, 6), (26, 7), (28, 8), (25, 9), (29, 0)] {
            arm()
            precondition(route(code))
            precondition(actions.last == .moveFocusedWindowToWorkspaceNumber(number))
            let count = actions.count
            precondition(route(code), "Held destination must not leak repeat digits or repeat the move")
            precondition(actions.count == count)
            precondition(route(code, [], .keyUp))
            precondition(!route(code), "Only one destination is captured")
        }
        precondition(!route(18, [.maskCommand, .maskAlternate]), "Former move chord must reach apps")
        for (code, number): (CGKeyCode, Int) in [(18, 1), (29, 0)] {
            tap()
            route(54, .maskCommand, .flagsChanged)
            let count = actions.count
            precondition(route(code, .maskCommand))
            precondition(actions.count == count + 1 && actions.last == .moveFocusedWindowToWorkspaceNumber(number),
                         "A destination overlapping the second tap must move, never switch workspaces")
            precondition(route(code, .maskCommand), "Overlapping destination repeats must be swallowed")
            route(54, [], .flagsChanged)
            precondition(route(code, [], .keyUp))
            precondition(actions.count == count + 1, "Releasing the second tap must not trigger another action")
            precondition(!route(code), "A completed move must leave ordinary digits alone")
        }
        tap(); precondition(!route(18), "Single tap must leave numbers alone")
        tap(55); tap(55); precondition(!route(18), "Left Command must not arm moves")
        arm(); precondition(!route(18, advance: 1.6), "Armed gesture expires")
        tap(); time += 0.5; tap(); precondition(!route(18), "Slow double tap must not arm")
        route(54, .maskCommand, .flagsChanged)
        route(54, [], .flagsChanged, advance: 0.5)
        tap(); precondition(!route(18), "Long press must not count as a tap")
        arm(); precondition(!route(0)); precondition(!route(18), "Other typing cancels and passes through")
        arm(); precondition(route(53)); precondition(!route(18), "Escape cancels")
        arm(); route(0, [], .leftMouseDown); precondition(!route(18), "Mouse clicks cancel")
        tap(); route(0, .maskCommand); route(54, .maskCommand, .flagsChanged)
        route(54, [], .flagsChanged); precondition(!route(18), "A Command shortcut between taps cancels")
        arm(); precondition(!route(18, .maskControl)); precondition(!route(18), "Modified numbers cancel and reach apps")
        arm(); route(54, .maskCommand, .flagsChanged); precondition(route(19, .maskCommand)); precondition(actions.last == .selectWorkspaceNumber(2, continueWindowCycle: false), "Right Command-number still switches instead of moving")
        route(54, [], .flagsChanged)
        var disabled = preferences.binding(.moveWindow); disabled.enabled = false
        precondition(preferences.set(disabled, for: .moveWindow) == nil)
        arm(); precondition(!route(18), "Disabling the binding disables the gesture")
        precondition(preferences.set(ShortcutCommand.moveWindow.defaultBinding, for: .moveWindow) == nil)
        monitor.isPresenting = true
        arm(); precondition(!route(18), "Switcher input must not arm a move")
        monitor.isPresenting = false
        preferences.isRecording = true
        arm(); precondition(!route(18))
        preferences.isRecording = false
        precondition(!route(18), "Recording must not leave an armed gesture behind")
    }
}
