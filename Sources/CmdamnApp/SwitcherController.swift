import AppKit
import CmdamnCore

@MainActor
final class SwitcherController {
    private enum WorkspaceChoice: Hashable {
        case named(UUID)
        case uncategorized
    }
    private let windowProvider = WindowProvider.shared
    private let shortcutMonitor = GlobalShortcutMonitor()
    private var eventGeneration: UInt64?
    private let panel = SwitcherPanel()
    private let assignmentFeedback = WorkspaceFeedback()
    private var workspaceCycle: WorkspaceCycleState?
    private let viewController = SwitcherViewController()
    private var state = SwitcherState()
    private var applicationToRestore: NSRunningApplication?
    let workspaces = WorkspaceStore()
    private var presentedWorkspace: WorkspaceChoice?
    private var preferredWindowIDs: [WorkspaceChoice: UInt32] = [:]
    private var manager: WorkspaceManager?
    private lazy var workspaceOptions = WorkspaceOptionsController(store: workspaces)
    private var searchAll = false
    private var sourceWindows: [WindowItem] = []
    private let previewCache = WorkspacePreviewCache()
    private var locationCache: [UInt32: WindowLocation.Label] = [:]
    private var locationCacheTime: TimeInterval = 0
    private var locationRefresh: Task<Void, Never>?
    private var activeAppPID: pid_t?
    private var appOnly = false
    private var uncategorizedOnly = false
    private lazy var overview: WorkspaceOverviewController = {
        let overview = WorkspaceOverviewController(store: workspaces, provider: windowProvider)
        overview.onWorkspaceSettings = { [weak self] id, host in
            self?.workspaceOptions.show(workspaceID: id, in: host)
        }
        overview.onSaveLayout = { [weak self, weak overview] window in
            self?.settingsManager().saveCurrentLayout(in: window) { [weak overview] message in overview?.showSaveFeedback(message) }
        }
        overview.settingsProvider = { [weak self] hub, section in
            guard let self else { return NSView() }
            let manager = self.settingsManager()
            return manager.makeSettingsView(section: section, onBack: { [weak hub] in hub?.showWindows() })
        }
        return overview
    }()
    private lazy var focusFollower: WorkspaceFocusFollower = {
        let follower = WorkspaceFocusFollower(store: workspaces, provider: windowProvider)
        follower.shouldFollowFocus = { [weak self] in
            guard let self else { return false }
            return self.workspaceCycle == nil && !self.panel.isVisible && !self.overview.isVisible && !ShortcutPreferences.shared.isRecording
        }
        follower.onFollow = { [weak self] window in
            guard let self else { return }
            let choice: WorkspaceChoice = self.workspaces.activeID.map(WorkspaceChoice.named) ?? .uncategorized
            self.presentedWorkspace = choice
            self.preferredWindowIDs[choice] = window.id
        }
        return follower
    }()
    private lazy var preferencesFiles: PreferencesFileController = {
        let files = PreferencesFileController(store: workspaces)
        files.onResult = { [weak self] message in self?.manager?.showPreferencesResult(message) }
        files.onImported = { [weak self] in
            NativeTheme.applyAppearance()
            guard let self else { return }
            self.focusFollower.suspendForProgrammaticActivation(settlingTime: 1.5)
            self.viewController.hoverSelectionEnabled = (UserDefaults.standard.object(forKey: SwitcherPreferences.hoverSelectionKey) as? Bool) ?? true
            self.manager?.hoverSelectionEnabled = self.viewController.hoverSelectionEnabled
            self.presentedWorkspace = self.workspaces.activeID.map(WorkspaceChoice.named) ?? .uncategorized
        }
        return files
    }()
    var onOpenPermissions: (() -> Void)?

    init() {
        presentedWorkspace = workspaces.isUncategorizedActive
            ? .uncategorized
            : workspaces.activeID.map(WorkspaceChoice.named)
        viewController.hoverSelectionEnabled = (UserDefaults.standard.object(forKey: SwitcherPreferences.hoverSelectionKey) as? Bool) ?? true
        panel.contentViewController = viewController
        panel.keyHandler = { [weak viewController] event in
            viewController?.handleKey(event) ?? false
        }
        viewController.onQueryChanged = { [weak self] query in self?.updateQuery(query) }
        viewController.onMove = { [weak self] offset in self?.moveSelection(by: offset) }
        viewController.onSelectIndex = { [weak self] index in self?.selectSelection(index: index) }
        viewController.onScrollRows = { [weak self] rows in self?.scrollWindows(by: rows) }
        viewController.onCommit = { [weak self] in self?.commitSelection() }
        viewController.onCancel = { [weak self] in self?.dismiss() }
        viewController.onWorkspaceOffset = { [weak self] offset in self?.cycleWorkspace(backward: offset < 0) }
        viewController.onWorkspaceSelected = { [weak self] index in
            guard let self, self.workspaceCycle != nil else { return }
            self.workspaceCycle?.select(index: index)
            self.showPendingWorkspace()
        }
        shortcutMonitor.onAction = { [weak self] action, generation in
            guard let self else { return }
            self.eventGeneration = generation
            self.handle(action)
            self.eventGeneration = nil
        }
        workspaces.onActivate = { [weak self] id in self?.activateWorkspace(id) }
        workspaces.onActivateUncategorized = { [weak self] in self?.activateUncategorized() }
        workspaces.onManage = { [weak self] in self?.manageWorkspaces() }
        workspaces.onOverview = { [weak self] in self?.openOverview() }
        viewController.onToggleScope = { [weak self] in self?.toggleScope() }
    }

    var isAccessibilityGranted: Bool { AccessibilityPermission.isGranted }

    @discardableResult
    func start(retry: Bool = false) -> Bool {
        windowProvider.startMonitoring()
        workspaces.reconcileWindowBindings(windowProvider.cachedWindows)
        // Permission requests must originate from an explicit user action.
        // Development rebuilds can invalidate TCC grants; stay quiet on launch.
        guard AccessibilityPermission.isGranted else { shortcutMonitor.stop(); focusFollower.stop(); return false }
        focusFollower.start()
        return shortcutMonitor.start(retry: retry)
    }

    func openSearch() {
        present(mode: .searching, searchGlobally: true)
    }

    func openOverview() {
        if panel.isVisible { dismiss(restorePreviousApplication: false) }
        // Resolve the real focused window before the hub becomes the frontmost app.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            overview.show(hoverSelectionEnabled: viewController.hoverSelectionEnabled)
            return
        }
        windowProvider.focusedWindow(excludingTransientWindows: true) { [weak self] window in
            guard let self else { return }
            self.overview.show(hoverSelectionEnabled: self.viewController.hoverSelectionEnabled,
                               preferredWindowID: window?.id)
        }
    }

    func manageWorkspaces() {
        if panel.isVisible { dismiss(restorePreviousApplication: false) }
        overview.show(hoverSelectionEnabled: viewController.hoverSelectionEnabled)
        overview.showSettings()
    }

    private func settingsManager() -> WorkspaceManager {
        if manager == nil { manager = WorkspaceManager(store: workspaces) }
        manager!.onImportPreferences = { [weak self] window in self?.preferencesFiles.importPreferences(in: window) }
        manager!.onExportPreferences = { [weak self] window in self?.preferencesFiles.exportPreferences(in: window) }
        manager!.onOpenPermissions = { [weak self] in self?.onOpenPermissions?() }
        manager!.hoverSelectionEnabled = viewController.hoverSelectionEnabled
        manager!.onHoverSelectionChanged = { [weak self] enabled in self?.viewController.hoverSelectionEnabled = enabled }
        return manager!
    }

    private func activateWorkspace(_ id: UUID) {
        activateWorkspaceChoice(.named(id))
    }

    private func activateUncategorized() {
        activateWorkspaceChoice(.uncategorized)
    }

    private func activateWorkspaceChoice(_ choice: WorkspaceChoice) {
        focusFollower.suspendForProgrammaticActivation(settlingTime: 1.5)
        let cached = windowProvider.cachedWindows
        let allWindows = cached.isEmpty ? windowProvider.currentWindows() : cached
        previewCache.prepare(windows: allWindows, groups: workspaces.groups) { id in
            workspaces.windows(in: id, from: allWindows)
        }
        rememberFrontmostWindow()
        let windows = windows(for: choice)
        let sequence = WorkspaceActivation.sequence(windows: windows, preferredID: preferredWindowIDs[choice])
        if let preferred = sequence.last { preferredWindowIDs[choice] = preferred.id }
        windowProvider.activateWorkspace(sequence)
        presentedWorkspace = choice
    }

    private func rememberFrontmostWindow() {
        guard let presentedWorkspace else { return }
        guard let frontmost = windows(for: presentedWorkspace)
            .min(by: { $0.lastSeenOrder < $1.lastSeenOrder }) else { return }
        preferredWindowIDs[presentedWorkspace] = frontmost.id
    }

    private func windows(for choice: WorkspaceChoice) -> [WindowItem] {
        switch choice {
        case .named(let id): previewCache.windows(in: id)
        case .uncategorized: previewCache.windows(in: nil)
        }
    }

    private func handle(_ action: ShortcutAction) {
        switch action {
        case .cycleWorkspaces(let backward):
            cycleWorkspace(backward: backward)
        case .workspaceModifierReleased:
            if panel.isVisible { commitSelection() }
        case .cancelWorkspaceCycleIfOutside:
            if panel.isVisible, !panel.frame.contains(NSEvent.mouseLocation) { dismiss() }
        case .cycleUncategorized(let backward):
            if panel.isVisible && uncategorizedOnly { moveSelection(by: backward ? -1 : 1) }
            else { present(mode: .cycling, cycleDirection: backward ? .backward : .forward, onlyUncategorized: true) }
        case .uncategorizedModifierReleased:
            if panel.isVisible, uncategorizedOnly { commitSelection() }
        case .moveFocusedWindowToWorkspaceNumber(let number):
            moveFocusedWindow(toWorkspaceNumber: number)
        case .cycleApp(let backward):
            if panel.isVisible && appOnly { moveSelection(by: backward ? -1 : 1) }
            else { present(mode: .cycling, activeAppOnly: true, cycleDirection: backward ? .backward : .forward) }
        case .typeText(let text):
            if panel.isVisible { updateQuery(state.query + text) }
        case .deleteCharacter:
            if panel.isVisible { updateQuery(String(state.query.dropLast())) }
        case .move(let offset):
            if panel.isVisible { moveSelection(by: offset) }
        case .commit:
            if panel.isVisible { commitSelection() }
        case .toggleScope:
            if panel.isVisible { toggleScope() }
        case .manageWorkspaces:
            if panel.isVisible { dismiss(restorePreviousApplication: false) }
            manageWorkspaces()
        case .selectWorkspaceNumber(let number, let continueWindowCycle):
            selectWorkspace(number: number, continueWindowCycle: continueWindowCycle)
        case .cycleForward:
            if !panel.isVisible { present(mode: .cycling) }
            else { moveSelection(by: 1) }
        case .cycleBackward:
            if !panel.isVisible { present(mode: .cycling, cycleDirection: .backward) }
            else { moveSelection(by: -1) }
        case .commandReleased:
            if panel.isVisible, state.mode == .cycling { commitSelection() }
        case .openSearch:
            openSearch()
        case .openOverview:
            openOverview()
        case .cancel:
            if panel.isVisible { dismiss(restorePreviousApplication: true) }
        }
    }

    private func cycleWorkspace(backward: Bool) {
        if !panel.isVisible || workspaceCycle == nil { present(mode: .cycling) }
        workspaceCycle?.advance(backward: backward)
        showPendingWorkspace()
    }

    private var pendingWorkspace: WorkspaceChoice? {
        guard let workspaceCycle else { return nil }
        return workspaceCycle.selection.map(WorkspaceChoice.named) ?? .uncategorized
    }

    private var pendingWorkspaceName: String {
        switch pendingWorkspace {
        case .named(let id): workspaces.groups.first { $0.id == id }?.name ?? "Workspace"
        case .uncategorized: "Uncategorized"
        case nil: workspaces.groups.first { $0.id == workspaces.activeID }?.name ?? "Uncategorized"
        }
    }

    private func showPendingWorkspace() {
        guard workspaceCycle != nil else { return }
        searchAll = false
        let query = state.query
        state.present(windows: scopedWindows(), mode: .cycling, externalWindows: outsideSearchCandidates())
        state.select(index: 0)
        if !query.isEmpty { state.updateQuery(query) }
        viewController.contextTitle = pendingWorkspaceName
        updateWorkspaceLabels()
        viewController.render(state: state, resetViewport: true)
    }

    private func moveFocusedWindow(toWorkspaceNumber number: Int) {
        let target: UUID?
        if number == 0 { target = nil }
        else {
            guard workspaces.groups.indices.contains(number - 1) else {
                assignmentFeedback.show("Workspace \(number) isn’t set up", detail: "Create it in Manage Workspaces first.")
                return
            }
            target = workspaces.groups[number - 1].id
        }
        windowProvider.focusedWindow { [weak self] window in
            guard let self else { return }
            guard let window else {
                self.assignmentFeedback.show("No window to move", detail: "Focus the window you want to organize, then try again.")
                return
            }
            if self.workspaces.move(window, to: target) {
                self.focusFollower.focusedWindowDidMove(window, from: self.windowProvider.cachedWindows)
                let name = self.workspaces.groups.first(where: { $0.id == target })?.name ?? "Uncategorized"
                self.assignmentFeedback.showMove(applicationName: window.applicationName, workspaceName: name)
            }
        }
    }

    private func selectWorkspace(number: Int, continueWindowCycle: Bool) {
        if continueWindowCycle, let cycle = workspaceCycle {
            let index = number == 0 ? cycle.workspaceIDs.count - 1 : number - 1
            guard number == 0 || workspaces.groups.indices.contains(index) else { return }
            workspaceCycle?.select(index: index)
            showPendingWorkspace()
            return
        }
        if number == 0 {
            if !continueWindowCycle, workspaces.isUncategorizedActive { return }
            if panel.isVisible { dismiss(restorePreviousApplication: false) }
            overview.hide()
            workspaces.activateUncategorized()
            if continueWindowCycle { present(mode: .cycling) }
            return
        }

        let index = number - 1
        guard workspaces.groups.indices.contains(index) else {
            NSSound.beep()
            return
        }
        let targetID = workspaces.groups[index].id
        if !continueWindowCycle, workspaces.activeID == targetID { return }
        if panel.isVisible { dismiss(restorePreviousApplication: false) }
        overview.hide()
        workspaces.activate(id: targetID)
        if continueWindowCycle { present(mode: .cycling) }
    }

    private func present(
        mode: SwitcherState.Mode,
        activeAppOnly: Bool = false,
        cycleDirection: SwitcherState.CycleDirection = .forward,
        searchGlobally: Bool = false,
        onlyUncategorized: Bool = false
    ) {
        // Search and window cycling share this panel. Neither may stack over
        // the separate overview panel when invoked from its keyboard shortcut.
        overview.hide()
        let currentInput = eventGeneration == nil || (eventGeneration == shortcutMonitor.generation
            && (mode == .searching || shortcutMonitor.hasActiveCycle))
        if currentInput {
            shortcutMonitor.isPresenting = true
            shortcutMonitor.capturesTyping = mode == .cycling
        }
        appOnly = activeAppOnly
        uncategorizedOnly = onlyUncategorized
        activeAppPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        workspaceCycle = mode == .cycling && !activeAppOnly && !onlyUncategorized
            ? WorkspaceCycleState(workspaceIDs: workspaces.groups.map(\.id), activeID: workspaces.activeID) : nil
        if currentInput { shortcutMonitor.allowsWorkspaceNavigation = workspaceCycle != nil }
        searchAll = searchGlobally || (workspaceCycle == nil && workspaces.activeID == nil && !workspaces.isUncategorizedActive)
        let allWindows = windowProvider.currentWindows()
        sourceWindows = allWindows
        viewController.preparePresentation(windows: allWindows)
        previewCache.prepare(windows: allWindows, groups: workspaces.groups) { id in
            workspaces.windows(in: id, from: allWindows)
        }
        let windows = scopedWindows()
        let name = pendingWorkspaceName
        viewController.contextTitle = onlyUncategorized ? "Uncategorized" : activeAppOnly ? "Current app" : (searchAll ? "All windows" : name)
        state.present(windows: windows, mode: mode, cycleDirection: cycleDirection, externalWindows: outsideSearchCandidates())
        updateWorkspaceLabels()
        resizePanel()
        viewController.render(state: state, resetViewport: true)
        centerPanel()

        if mode == .searching {
            applicationToRestore = NSWorkspace.shared.frontmostApplication
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            viewController.focusSearch()
        } else {
            panel.orderFrontRegardless()
        }
        refreshLocationsAfterPresentation()
    }

    private func centerPanel() {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let panelFrame = panel.frame
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - panelFrame.width / 2,
            y: max(frame.minY + 24, min(frame.midY - panelFrame.height / 2 + 40,
                                       frame.maxY - panelFrame.height - 24))
        ))
    }

    private func updateQuery(_ query: String) {
        state.updateQuery(query)
        viewController.render(state: state, resetViewport: true)
    }

    private func moveSelection(by offset: Int) {
        let previousIndex = state.selectedIndex
        state.moveSelection(by: offset)
        viewController.renderSelection(state: state, previousIndex: previousIndex)
    }

    private func selectSelection(index: Int) {
        let previousIndex = state.selectedIndex
        guard previousIndex != index else { return }
        state.select(index: index)
        viewController.renderSelection(state: state, previousIndex: previousIndex)
    }

    private func scrollWindows(by rows: Int) {
        guard let index = viewController.scrollSelection(by: rows, selectedIndex: state.selectedIndex) else { return }
        state.select(index: index)
        viewController.render(state: state)
    }

    private func scopedWindows() -> [WindowItem] {
        if uncategorizedOnly { return previewCache.windows(in: nil) }
        if appOnly { return sourceWindows.filter { $0.processIdentifier == activeAppPID } }
        if !searchAll, workspaceCycle != nil { return previewCache.windows(in: workspaceCycle?.selection) }
        if !searchAll, workspaces.isUncategorizedActive { return previewCache.windows(in: nil) }
        if !searchAll, let id = workspaces.activeID { return previewCache.windows(in: id) }
        return sourceWindows
    }

    /// Outside windows are recovery results only after typing. App-only
    /// switching and global search retain their existing single search scope.
    private func outsideSearchCandidates() -> [WindowItem] {
        guard !appOnly, !searchAll else { return [] }
        return sourceWindows
    }

    private func updateWorkspaceLabels() {
        viewController.workspaceTabs = workspaceCycle == nil ? [] : workspaces.groups.map { group in
            SwitcherViewController.WorkspaceTab(name: group.name, count: previewCache.windows(in: group.id).count)
        } + [.init(name: "Uncategorized", count: previewCache.windows(in: nil).count)]
        viewController.selectedWorkspaceIndex = workspaceCycle?.selectedIndex ?? 0
        viewController.workspaceLabels = previewCache.labels
        viewController.locationLabels = locationCache
    }

    private func refreshLocationsAfterPresentation() {
        locationRefresh?.cancel()
        guard ProcessInfo.processInfo.systemUptime - locationCacheTime > 2 else { return }
        locationRefresh = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard let self, self.panel.isVisible else { return }
            self.locationCache = WindowLocation.labels(for: self.sourceWindows)
            self.locationCacheTime = ProcessInfo.processInfo.systemUptime
            self.viewController.locationLabels = self.locationCache
            self.viewController.render(state: self.state)
        }
    }

    private func toggleScope() {
        appOnly = false
        uncategorizedOnly = false
        searchAll.toggle()
        let query = state.query
        let mode = state.mode
        state.present(windows: scopedWindows(), mode: mode, externalWindows: outsideSearchCandidates())
        updateWorkspaceLabels()
        state.updateQuery(query)
        let name = pendingWorkspaceName
        viewController.contextTitle = searchAll ? "All windows" : name
        viewController.render(state: state, resetViewport: true)
    }

    private func resizePanel() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 700)
        let size = SwitcherViewController.panelSize(in: frame)
        viewController.setPanelSize(size)
        panel.setContentSize(size)
    }

    private func commitSelection() {
        let selection = state.selection
        let pending = pendingWorkspace
        let query = state.query
        let wasUncategorized = uncategorizedOnly && !state.selectionIsExternal
        // An empty query can select an empty workspace; no search result cannot.
        guard selection != nil || (pending != nil && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) else {
            dismiss(restorePreviousApplication: true)
            return
        }
        var destination = pending
        if let selection, pending != nil {
            destination = previewCache.owners[selection.id].map(WorkspaceChoice.named) ?? .uncategorized
        }
        dismiss(restorePreviousApplication: false)
        if let destination {
            if let selection { preferredWindowIDs[destination] = selection.id }
            switch destination {
            case .named(let id):
                guard workspaces.groups.contains(where: { $0.id == id }) else { return }
                if workspaces.activeID != id { workspaces.activate(id: id); return }
            case .uncategorized:
                if !workspaces.isUncategorizedActive { workspaces.activateUncategorized(); return }
            }
        }
        if wasUncategorized { workspaces.activateUncategorized() }
        if let selection {
            focusFollower.suspendForProgrammaticActivation(settlingTime: 1.5)
            windowProvider.activate(selection)
        }
    }

    private func dismiss(restorePreviousApplication: Bool = true) {
        locationRefresh?.cancel()
        viewController.cancelHoverSelection()
        workspaceCycle = nil
        shortcutMonitor.endPresentation(ifGeneration: eventGeneration)
        panel.orderOut(nil)
        if restorePreviousApplication {
            applicationToRestore?.activate()
        }
        applicationToRestore = nil
    }
}
