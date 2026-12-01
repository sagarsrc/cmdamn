import AppKit
import CmdamnCore

/// Observes external window focus. Following updates Cmdamn's scope only; it
/// never activates an application, raises a window, or changes membership.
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
            if self.store.followFocusedWindow(window, from: windows) { self.onFollow?(window) }
        }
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
    }
}
