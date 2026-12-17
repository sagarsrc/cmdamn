import AppKit
import CmdamnCore

/// Observes external window focus. Following updates Cmdamn's scope only; it
/// never activates an application, raises a window, or changes membership.
/// The one membership exception: a window that has just appeared (a newly
/// opened app) is adopted into the active named workspace instead of pulling
/// the scope back to Uncategorized. App rules and manual moves still win.
@MainActor
final class WorkspaceFocusFollower: NSObject {
    static let defaultsKey = "followFocusedWindowWorkspace"
    var isEnabled: () -> Bool = {
        (UserDefaults.standard.object(forKey: defaultsKey) as? Bool) ?? true
    }
    /// Root controller suppresses following while its switchers/settings own UI.
    var shouldFollowFocus: () -> Bool = { true }
    var onFollow: ((WindowItem) -> Void)?
    private let store: WorkspaceStore
    private let provider: WindowProvider
    private var pollingTask: Task<Void, Never>?
    private var requestInFlight = false
    private var gate = FocusObservationGate()
    private var adoption = NewWindowAdoption()

    init(store: WorkspaceStore, provider: WindowProvider) {
        self.store = store
        self.provider = provider
        super.init()
    }

    func start() {
        guard pollingTask == nil else { return }
        provider.startMonitoring()
        NSWorkspace.shared.notificationCenter.addObserver(self,
            selector: #selector(applicationActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        pollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.probeFocusedWindow()
                do { try await Task.sleep(for: .milliseconds(350)) }
                catch { return }
            }
        }
    }

    func stop() {
        pollingTask?.cancel()
        pollingTask = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        invalidatePendingObservation()
        adoption.reset()
    }

    /// A manual move changes ownership without changing window focus, so the
    /// normal focus-identity debounce cannot discover the new scope. The caller
    /// supplies the actual focused window it just resolved and successfully moved.
    func focusedWindowDidMove(_ window: WindowItem, from windows: [WindowItem]) {
        invalidatePendingObservation()
        guard isEnabled(), store.followFocusedWindow(window, from: windows) else { return }
        onFollow?(window)
    }

    func suspendForProgrammaticActivation(settlingTime: TimeInterval = 0.8) {
        gate.suspend(until: ProcessInfo.processInfo.systemUptime + max(0, settlingTime))
        requestInFlight = false
        // If an explicit empty-workspace switch happens before the initial
        // polling confirmation, establish its unchanged focused window as the
        // baseline without following it back to the old workspace.
        if !gate.hasConfirmedFocus {
            let token = gate.generation
            provider.focusedWindow(excludingTransientWindows: true) { [weak self] window in
                guard let self, self.gate.generation == token, let window else { return }
                self.gate.establishBaseline(window)
            }
        }
    }

    @objc private func applicationActivated(_ notification: Notification) {
        invalidatePendingObservation()
        probeFocusedWindow()
    }

    private func invalidatePendingObservation() {
        gate.invalidate()
        requestInFlight = false
    }

    private func probeFocusedWindow() {
        let now = ProcessInfo.processInfo.systemUptime
        guard isEnabled(), shouldFollowFocus(), gate.canObserve(at: now),
              let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              frontmost.bundleIdentifier != "com.sagarsarkale.cmdamn",
              frontmost.activationPolicy == .regular else {
            invalidatePendingObservation()
            return
        }
        guard !requestInFlight else { return }
        requestInFlight = true
        let token = gate.generation
        let pid = frontmost.processIdentifier
        provider.focusedWindow(excludingTransientWindows: true) { [weak self] window in
            guard let self, self.gate.generation == token else { return }
            self.requestInFlight = false
            guard self.isEnabled(), self.shouldFollowFocus(),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  let window, window.processIdentifier == pid else {
                self.gate.invalidate()
                return
            }
            guard self.gate.observe(window, token: token, at: ProcessInfo.processInfo.systemUptime) else { return }
            let windows = self.provider.cachedWindows
            // The resolved focused AX element must still belong to the current
            // catalog snapshot. Ignore temporary/unknown focus instead of using
            // an application-level or cached-MRU guess.
            guard windows.contains(where: {
                $0.id == window.id && $0.processIdentifier == window.processIdentifier
                    && $0.sessionIdentifier == window.sessionIdentifier
            }) else { return }
            if self.adoptIfNew(window, from: windows) { return }
            if self.store.followFocusedWindow(window, from: windows) { self.onFollow?(window) }
        }
    }

    /// A freshly opened app must not yank the scope to Uncategorized. When the
    /// confirmed focused window is one the catalog has just gained, adopt it —
    /// and any same-app windows that appeared alongside it — into the active
    /// named workspace. Windows that already existed keep the normal follow
    /// behavior, so deliberately uncategorized windows are never re-captured.
    private func adoptIfNew(_ window: WindowItem, from windows: [WindowItem]) -> Bool {
        let arrivals = adoption.newArrivals(in: windows)
        guard arrivals.contains(where: { $0.id == window.id }),
              store.allowsAutomaticAdoption(of: window),
              let activeID = store.activeID,
              store.groups.contains(where: { $0.id == activeID }) else { return false }
        let adopted = arrivals.filter {
            $0.processIdentifier == window.processIdentifier
                && store.allowsAutomaticAdoption(of: $0)
                && store.owner(of: $0, excluding: nil, from: windows) == nil
        }
        guard !adopted.isEmpty else { return false }
        for candidate in adopted { store.move(candidate, to: activeID) }
        onFollow?(window)
        return true
    }

    isolated deinit {
        pollingTask?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}

/// Two consecutive observations debounce activation transitions. A generation
/// invalidates pending asynchronous AX replies on suspension/app changes.
private struct FocusObservationGate {
    private struct Identity: Equatable {
        let id: UInt32
        let pid: Int32
        let session: String?
        init(_ window: WindowItem) { id = window.id; pid = window.processIdentifier; session = window.sessionIdentifier }
    }
    private(set) var generation: UInt64 = 0
    private var suspendedUntil: TimeInterval = 0
    private var candidate: Identity?
    private var confirmed: Identity?
    var hasConfirmedFocus: Bool { confirmed != nil }

    mutating func establishBaseline(_ window: WindowItem) {
        if confirmed == nil { confirmed = Identity(window) }
    }

    func canObserve(at now: TimeInterval) -> Bool { now >= suspendedUntil }

    mutating func invalidate() {
        generation &+= 1
        candidate = nil
    }

    mutating func suspend(until deadline: TimeInterval) {
        invalidate()
        suspendedUntil = max(suspendedUntil, deadline)
    }

    mutating func observe(_ window: WindowItem, token: UInt64, at now: TimeInterval) -> Bool {
        guard token == generation, canObserve(at: now) else { return false }
        let identity = Identity(window)
        guard candidate == identity else { candidate = identity; return false }
        guard confirmed != identity else { return false }
        confirmed = identity
        return true
    }
}

extension WorkspaceFocusFollower {
    static func runChecks() {
        let first = WindowItem(id: 1, processIdentifier: 10, applicationName: "Shared app", title: "Project A", lastSeenOrder: 0, sessionIdentifier: "focus-check")
        let second = WindowItem(id: 2, processIdentifier: 10, applicationName: "Shared app", title: "Project B", lastSeenOrder: 1, sessionIdentifier: "focus-check")
        var gate = FocusObservationGate()
        let originalToken = gate.generation
        precondition(!gate.observe(first, token: originalToken, at: 0), "One transient focus sample must not switch workspace")
        precondition(gate.observe(first, token: originalToken, at: 0.35), "Two stable actual-window samples must follow focus")
        precondition(!gate.observe(second, token: originalToken, at: 0.7), "Changing windows inside the same app must restart confirmation")
        precondition(gate.observe(second, token: originalToken, at: 1.05), "Same-app window changes must remain observable")
        gate.suspend(until: 3)
        precondition(!gate.observe(first, token: originalToken, at: 4), "A stale reply from before suspension must be discarded")
        let suspendedToken = gate.generation
        precondition(!gate.observe(first, token: suspendedToken, at: 2.9), "Programmatic window raising must stay suspended through settling")
        precondition(!gate.observe(first, token: suspendedToken, at: 3), "Following must require fresh confirmation after settling")
        precondition(gate.observe(first, token: suspendedToken, at: 3.35), "Stable external focus may resume after settling")
        precondition(!gate.observe(first, token: suspendedToken, at: 3.7), "Unchanged confirmed focus must not repeatedly follow or publish")
        gate.suspend(until: 5)
        let emptySwitchToken = gate.generation
        precondition(!gate.observe(first, token: emptySwitchToken, at: 5) && !gate.observe(first, token: emptySwitchToken, at: 5.35), "An explicit empty workspace must not bounce back to its unchanged preexisting focused window")
        precondition(!gate.observe(second, token: emptySwitchToken, at: 5.7) && gate.observe(second, token: emptySwitchToken, at: 6.05), "A new external window must follow normally after an empty-workspace switch")
        var startupGate = FocusObservationGate()
        startupGate.suspend(until: 1)
        startupGate.establishBaseline(first)
        let startupToken = startupGate.generation
        precondition(!startupGate.observe(first, token: startupToken, at: 1) && !startupGate.observe(first, token: startupToken, at: 1.35), "Seeding actual focus during an immediate startup switch must prevent empty-workspace bounce")
        gate.invalidate()
        precondition(!gate.observe(second, token: suspendedToken, at: 4), "Application change must cancel pending old focus replies")

        var adoption = NewWindowAdoption()
        let third = WindowItem(id: 3, processIdentifier: 20, applicationName: "New app", title: "Document", lastSeenOrder: 2, sessionIdentifier: "focus-check")
        precondition(adoption.newArrivals(in: [first, second]).isEmpty, "The seeding snapshot must not report existing windows as new")
        precondition(adoption.newArrivals(in: [first, second]).isEmpty, "An unchanged catalog must not report arrivals")
        precondition(adoption.newArrivals(in: [first, second, third]).map(\.id) == [3], "Only the just-appeared window may be adopted")
        precondition(adoption.newArrivals(in: [first, third]).isEmpty, "A departed window must not resurface as new while siblings persist")
        precondition(adoption.newArrivals(in: [first, second, third]).isEmpty, "A temporary catalog gap must not make an existing window eligible for adoption")
        adoption.reset()
        precondition(adoption.newArrivals(in: [first, second, third]).isEmpty, "Restart must reseed without adopting the whole catalog")

        checkFocusedWindowMove()
        checkRemovedWindowAdoption()
    }

    private static func checkRemovedWindowAdoption() {
        let suite = "com.sagarsarkale.cmdamn.check.adoption.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore(defaults: defaults, observeChanges: false)
        let group = store.create(name: "Project")!
        let first = WindowItem(id: 1, processIdentifier: -1, applicationName: "Fixture", title: "First", lastSeenOrder: 0, sessionIdentifier: "adoption-check")
        let removed = WindowItem(id: 2, processIdentifier: -1, applicationName: "Fixture", title: "Removed", lastSeenOrder: 1, sessionIdentifier: "adoption-check")
        let fresh = WindowItem(id: 3, processIdentifier: -1, applicationName: "Fixture", title: "New", lastSeenOrder: 2, sessionIdentifier: "adoption-check")
        let follower = WorkspaceFocusFollower(store: store, provider: .shared)
        let cache = WorkspacePreviewCache()
        func prepare(_ windows: [WindowItem]) {
            cache.prepare(windows: windows, groups: store.groups) { store.windows(in: $0, from: windows) }
        }
        store.move(removed, to: group)
        prepare([first, removed])
        precondition(!follower.adoptIfNew(first, from: [first]))
        store.unassign(removed, from: group)
        prepare([first, removed])
        precondition(cache.windows(in: group).isEmpty && cache.windows(in: nil).count == 2,
                     "Removing a member must invalidate previews with unchanged window identities")
        precondition(!follower.adoptIfNew(removed, from: [first, removed]),
                     "A removal before the first focus sample must not be adopted back")
        precondition(!follower.adoptIfNew(first, from: [first]))
        precondition(!follower.adoptIfNew(removed, from: [first, removed]),
                     "A catalog gap must not recapture a removed window")
        precondition(follower.adoptIfNew(fresh, from: [first, removed, fresh]),
                     "A genuinely new window must still join the active workspace")
        precondition(store.windows(in: group, from: [first, removed, fresh]).map(\.id) == [fresh.id])
        store.move(fresh, to: nil)
        precondition(!store.allowsAutomaticAdoption(of: fresh), "Moving to Uncategorized must prevent adoption")
        store.assignApp(bundleID: first.applicationName, to: group)
        store.unassign(first, from: group)
        let reloaded = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(!reloaded.allowsAutomaticAdoption(of: first), "Persisted rule exclusions must prevent adoption")
    }

    private static func checkFocusedWindowMove() {
        let suite = "com.sagarsarkale.cmdamn.check.focused-move.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = WorkspaceStore(defaults: defaults, observeChanges: false)
        let source = store.create(name: "Source project")!
        let destination = store.create(name: "Other project")!
        let browser = WindowItem(id: 1, processIdentifier: -1, applicationName: "Browser fixture", title: "Project", lastSeenOrder: 0, sessionIdentifier: "move-check")
        let other = WindowItem(id: 2, processIdentifier: -2, applicationName: "Other fixture", title: "Inbox", lastSeenOrder: 1, sessionIdentifier: "move-check")
        let windows = [browser, other]
        store.assignApp(bundleID: browser.applicationName, to: source)
        store.activate(id: source)
        let follower = WorkspaceFocusFollower(store: store, provider: .shared)
        follower.isEnabled = { true }
        let token = follower.gate.generation
        precondition(!follower.gate.observe(browser, token: token, at: 0))
        precondition(follower.gate.observe(browser, token: token, at: 0.35))
        let cache = WorkspacePreviewCache()
        func prepare() {
            cache.prepare(windows: windows, groups: store.groups) { store.windows(in: $0, from: windows) }
        }
        prepare()
        precondition(cache.windows(in: source).map(\.id) == [browser.id])
        var activations = 0
        var followed: UInt32?
        store.onActivate = { _ in activations += 1 }
        store.onActivateUncategorized = { activations += 1 }
        follower.onFollow = { followed = $0.id }
        precondition(store.move(browser, to: nil))
        precondition(store.activeID == source, "Membership moves alone leave the old scope active")
        precondition(!follower.gate.observe(browser, token: token, at: 0.7), "Unchanged focus cannot repair a membership-only move")
        follower.focusedWindowDidMove(browser, from: windows)
        precondition(store.activeID == nil && store.isUncategorizedActive && followed == browser.id,
                     "Moving the focused browser to 0 must immediately select Uncategorized")
        precondition(follower.gate.generation != token, "A move must discard pre-move focus replies")
        prepare()
        precondition(cache.windows(in: source).isEmpty && cache.windows(in: nil).map(\.id) == [browser.id, other.id],
                     "Reopening the switcher must expose all Uncategorized windows with unchanged catalog identities")
        let persisted = WorkspaceStore(defaults: defaults, observeChanges: false)
        precondition(persisted.isUncategorizedActive && persisted.uncategorizedWindows(from: windows).count == 2,
                     "The move's scope and app-rule exclusion must survive reload")
        precondition(store.move(browser, to: destination))
        follower.focusedWindowDidMove(browser, from: windows)
        precondition(store.activeID == destination && !store.isUncategorizedActive,
                     "Moving the same focused window to a named workspace must follow its new owner")
        follower.isEnabled = { false }
        followed = nil
        precondition(store.move(browser, to: nil))
        follower.focusedWindowDidMove(browser, from: windows)
        precondition(store.activeID == destination && followed == nil, "Disabled focus following must preserve scope after a move")
        precondition(activations == 0, "Following a moved window must never raise other windows")
    }
}
