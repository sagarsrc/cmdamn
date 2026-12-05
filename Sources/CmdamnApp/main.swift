import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var switcher: SwitcherController?
    private var statusItem: NSStatusItem?
    private var healthItem: NSMenuItem?
    private var healthTimer: Timer?
    private var workspaceTimer: Timer?
    private var activeWorkspaceItem: NSMenuItem?
    private var lastAccessState: String?
    private lazy var onboarding: OnboardingController = {
        let flow = OnboardingController()
        flow.onCheckAccess = { [weak self] in self?.refreshAccess(retry: true) ?? false }
        flow.onFinish = { [weak self] in self?.switcher?.openOverview() }
        return flow
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NativeTheme.applyAppearance()
        NSApp.applicationIconImage = CmdamnBrand.image
        if CommandLine.arguments.contains("--diagnose-windows") {
            let windows = WindowProvider().currentWindows()
            let locations = WindowLocation.labels(for: windows)
            let store = WorkspaceStore(observeChanges: false)
            print("Discovered \(windows.count) windows")
            for window in windows {
                let workspace = store.groups.first { group in
                    store.windows(in: group.id, from: windows).contains { $0.id == window.id }
                }?.name ?? "Uncategorized"
                print("\(window.applicationName) [\(window.windowNumber.map(String.init) ?? "unknown")] workspace=\(workspace), \(locations[window.id]?.detail ?? "location unavailable")")
            }
            NSApp.terminate(nil)
            return
        }

        let switcher = SwitcherController()
        self.switcher = switcher
        switcher.onOpenPermissions = { [weak self] in self?.requestPermission() }
        let monitorStarted = switcher.start()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = CmdamnBrand.menuBarImage
        item.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        let activeWorkspace = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        menu.addItem(activeWorkspace)
        activeWorkspaceItem = activeWorkspace
        menu.addItem(NSMenuItem.separator())
        let search = NSMenuItem(title: "Search Windows", action: #selector(openSearch), keyEquivalent: "")
        search.target = self
        menu.addItem(search)
        let overview = NSMenuItem(title: "Workspace Overview…", action: #selector(openOverview), keyEquivalent: "")
        overview.target = self
        menu.addItem(overview)
        let manage = NSMenuItem(title: "Settings…", action: #selector(manageWorkspaces), keyEquivalent: ",")
        manage.target = self
        menu.addItem(manage)
        menu.addItem(NSMenuItem.separator())

        let health = NSMenuItem(
            title: switcher.isAccessibilityGranted && monitorStarted
                ? "Window switching: Ready"
                : "Window switching: Setup needed",
            action: nil, keyEquivalent: "")
        menu.addItem(health)
        healthItem = health
        let permission = NSMenuItem(
            title: "Setup & Permissions…",
            action: #selector(requestPermission),
            keyEquivalent: ""
        )
        permission.target = self
        menu.addItem(permission)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Cmdamn", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
        refreshWorkspaceBadge()
        workspaceTimer = Timer.scheduledTimer(timeInterval: 0.4, target: self, selector: #selector(refreshWorkspaceBadge), userInfo: nil, repeats: true)
        healthTimer = Timer.scheduledTimer(timeInterval: 2, target: self, selector: #selector(checkAccessSilently), userInfo: nil, repeats: true)
        if CommandLine.arguments.contains("--workspace-overview") {
            switcher.openOverview()
        } else if CommandLine.arguments.contains("--manage-workspaces") {
            switcher.manageWorkspaces()
        } else if CommandLine.arguments.contains("--onboarding") || !UserDefaults.standard.bool(forKey: "onboarding.completed.v1") {
            onboarding.show()
        } else if switcher.workspaces.groups.isEmpty {
            switcher.openOverview()
        }
    }

    @objc private func openSearch() {
        switcher?.openSearch()
    }

    @objc private func openOverview() { switcher?.openOverview() }

    @objc private func manageWorkspaces() { switcher?.manageWorkspaces() }

    @objc private func requestPermission() {
        if OnboardingController.isCompleted { onboarding.showPermissionStatus() }
        else { onboarding.show() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        onboarding.refreshIfVisible()
    }

    @objc private func checkAccessSilently() { _ = refreshAccess() }

    @objc private func refreshWorkspaceBadge() {
        guard let store = switcher?.workspaces else { return }
        let name: String
        let number: Int
        if !store.isUncategorizedActive, let index = store.groups.firstIndex(where: { $0.id == store.activeID }) {
            number = index + 1
            name = "\(index + 1) · \(store.groups[index].name)"
        } else {
            number = 0
            name = "0 · Uncategorized"
        }
        // The Command icon and slot number are enough in the crowded menu bar.
        let title = " \(number)"
        if statusItem?.button?.title != title {
            statusItem?.button?.title = title
        }
        if statusItem?.button?.toolTip != "Cmdamn · Active workspace: \(name)" {
            statusItem?.button?.toolTip = "Cmdamn · Active workspace: \(name)"
            statusItem?.button?.setAccessibilityLabel("Cmdamn, active workspace \(name)")
            activeWorkspaceItem?.title = "Active workspace: \(name)"
        }
    }

    private func refreshAccess(retry: Bool = false) -> Bool {
        let status = PermissionStatus.snapshot()
        let state = "\(status.accessibility):\(status.inputMonitoring)"
        let changed = lastAccessState != state
        lastAccessState = state
        let ready = switcher?.start(retry: retry || changed) ?? false
        healthItem?.title = ready ? "Window switching: Ready" : "Window switching: Setup needed"
        return ready
    }
}

if WorkspaceCLI.run(arguments: Array(CommandLine.arguments.dropFirst())) { exit(0) }

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.run()
