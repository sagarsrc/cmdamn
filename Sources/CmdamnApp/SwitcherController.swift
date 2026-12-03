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
    private let panel = SwitcherPanel()
    private let assignmentFeedback = WorkspaceFeedback()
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
            return !self.panel.isVisible && !self.overview.isVisible && !ShortcutPreferences.shared.isRecording
        }
        follower.onFollow = { [weak self] window in
            guard let self else { return }
            let choice: WorkspaceChoice = self.workspaces.activeID.map(WorkspaceChoice.named) ?? .uncategorized
            self.presentedWorkspace = choice
            self.preferredWindowIDs[choice] = window.id
        }
        follower.onAdopt = { [weak self] window, group in
            self?.assignmentFeedback.show("Added to \(group.name)", detail: "\(window.applicationName) · \(window.title)")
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
        viewController.onCommit = { [weak self] in self?.commitSelection() }
        viewController.onCancel = { [weak self] in self?.dismiss() }
        shortcutMonitor.onAction = { [weak self] action in self?.handle(action) }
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
        rememberFrontmostWindow()
        let cached = windowProvider.cachedWindows
        let allWindows = cached.isEmpty ? windowProvider.currentWindows() : cached
        let windows = windows(for: choice, from: allWindows)
        let sequence = WorkspaceActivation.sequence(windows: windows, preferredID: preferredWindowIDs[choice])
        if let preferred = sequence.last { preferredWindowIDs[choice] = preferred.id }
        for window in sequence { windowProvider.activate(window) }
        presentedWorkspace = choice
    }

    private func rememberFrontmostWindow() {
        guard let presentedWorkspace else { return }
        let cached = windowProvider.cachedWindows
        let allWindows = cached.isEmpty ? windowProvider.currentWindows() : cached
        guard let frontmost = windows(for: presentedWorkspace, from: allWindows)
            .min(by: { $0.lastSeenOrder < $1.lastSeenOrder }) else { return }
        preferredWindowIDs[presentedWorkspace] = frontmost.id
    }

    private func windows(for choice: WorkspaceChoice, from allWindows: [WindowItem]) -> [WindowItem] {
        switch choice {
        case .named(let id): workspaces.windows(in: id, from: allWindows)
        case .uncategorized: workspaces.uncategorizedWindows(from: allWindows)
        }
    }

    private func handle(_ action: ShortcutAction) {
        switch action {
        case .cycleWorkspaces(let backward):
            cycleWorkspace(backward: backward)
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
        let count = workspaces.groups.count + 1
        guard count > 1 else { return }
        let current = workspaces.activeID.flatMap { id in workspaces.groups.firstIndex { $0.id == id } }
            ?? workspaces.groups.count
        let next = (current + (backward ? count - 1 : 1)) % count
        if panel.isVisible { dismiss(restorePreviousApplication: false) }
        overview.hide()
        if next == workspaces.groups.count {
            workspaces.activateUncategorized()
            assignmentFeedback.show("0  Uncategorized", detail: "Option + Tab to switch workspace")
        } else {
            let group = workspaces.groups[next]
            workspaces.activate(id: group.id)
            assignmentFeedback.show("\(next + 1)  \(group.name)", detail: "Option + Tab to switch workspace")
        }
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
                let name = self.workspaces.groups.first(where: { $0.id == target })?.name ?? "Uncategorized"
                self.assignmentFeedback.show("Moved to \(name)", detail: "\(window.applicationName) · \(window.title)")
            }
        }
    }

    private func selectWorkspace(number: Int, continueWindowCycle: Bool) {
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
        shortcutMonitor.isPresenting = true
        shortcutMonitor.capturesTyping = mode == .cycling
        appOnly = activeAppOnly
        uncategorizedOnly = onlyUncategorized
        activeAppPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        searchAll = searchGlobally || (workspaces.activeID == nil && !workspaces.isUncategorizedActive)
        let allWindows = windowProvider.currentWindows()
        sourceWindows = allWindows
        if mode == .cycling, !activeAppOnly, !onlyUncategorized, !searchAll,
           let fallback = workspaces.fallbackFromEmptyUncategorized(from: allWindows) {
            presentedWorkspace = .named(fallback)
        }
        let windows = scopedWindows()
        let name = workspaces.isUncategorizedActive
            ? "Uncategorized"
            : workspaces.groups.first(where: { $0.id == workspaces.activeID })?.name
        viewController.contextTitle = onlyUncategorized ? "Uncategorized" : activeAppOnly ? "Current app" : (searchAll ? "All windows" : (name ?? "Workspace"))
        state.present(windows: windows, mode: mode, cycleDirection: cycleDirection, externalWindows: outsideSearchCandidates())
        updateWorkspaceLabels()
        viewController.render(state: state)

        resizePanel()
        centerPanel()

        if mode == .searching {
            applicationToRestore = NSWorkspace.shared.frontmostApplication
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            viewController.focusSearch()
        } else {
            panel.orderFrontRegardless()
        }
    }

    private func centerPanel() {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let panelFrame = panel.frame
        panel.setFrameOrigin(NSPoint(
            x: frame.midX - panelFrame.width / 2,
            y: frame.midY - panelFrame.height / 2 + 40
        ))
    }

    private func updateQuery(_ query: String) {
        state.updateQuery(query)
        viewController.render(state: state)
        resizePanel()
    }

    private func moveSelection(by offset: Int) {
        state.moveSelection(by: offset)
        viewController.render(state: state)
    }

    private func selectSelection(index: Int) {
        guard state.selectedIndex != index else { return }
        state.select(index: index)
        viewController.render(state: state)
    }

    private func scopedWindows() -> [WindowItem] {
        if uncategorizedOnly { return workspaces.uncategorizedWindows(from: sourceWindows) }
        if appOnly { return sourceWindows.filter { $0.processIdentifier == activeAppPID } }
        if !searchAll, workspaces.isUncategorizedActive { return workspaces.uncategorizedWindows(from: sourceWindows) }
        if !searchAll, let id = workspaces.activeID { return workspaces.windows(in: id, from: sourceWindows) }
        return sourceWindows
    }

    /// Outside windows are recovery results only after typing. App-only
    /// switching and global search retain their existing single search scope.
    private func outsideSearchCandidates() -> [WindowItem] {
        guard !appOnly, !searchAll else { return [] }
        return sourceWindows
    }

    private func updateWorkspaceLabels() {
        viewController.workspaceLabels = [:]
        guard !outsideSearchCandidates().isEmpty else { return }
        for group in workspaces.groups {
            for window in workspaces.windows(in: group.id, from: sourceWindows) {
                viewController.workspaceLabels[window.id] = group.name
            }
        }
        for window in workspaces.uncategorizedWindows(from: sourceWindows) {
            viewController.workspaceLabels[window.id] = "Uncategorized"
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
        let name = workspaces.isUncategorizedActive
            ? "Uncategorized"
            : (workspaces.groups.first(where: { $0.id == workspaces.activeID })?.name ?? "Workspace")
        viewController.contextTitle = searchAll ? "All windows" : name
        viewController.render(state: state)
        resizePanel()
    }

    private func resizePanel() {
        let rows = max(1, min(SwitcherViewController.maximumVisibleRows, state.visibleWindows.count))
        let queryHeight = state.mode == .searching || !state.query.isEmpty ? 44 : 0
        let sectionHeight = state.externalSectionStart == nil ? 0 : 26
        panel.setContentSize(NSSize(width: 520, height: CGFloat(rows * 50 + queryHeight + sectionHeight + 78)))
    }

    private func commitSelection() {
        guard let selection = state.selection else {
            dismiss(restorePreviousApplication: true)
            return
        }
        let wasUncategorized = uncategorizedOnly && !state.selectionIsExternal
        dismiss(restorePreviousApplication: false)
        if wasUncategorized { workspaces.activateUncategorized() }
        windowProvider.activate(selection)
    }

    private func dismiss(restorePreviousApplication: Bool = true) {
        shortcutMonitor.isPresenting = false
        shortcutMonitor.capturesTyping = false
        panel.orderOut(nil)
        if restorePreviousApplication {
            applicationToRestore?.activate()
        }
        applicationToRestore = nil
    }
}
