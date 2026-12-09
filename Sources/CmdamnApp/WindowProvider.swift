import AppKit
@preconcurrency import ApplicationServices
import CmdamnCore

final class WindowProvider: @unchecked Sendable {
    static let shared = WindowProvider()
    private static let catalog = WindowCatalog()
    func startMonitoring() { Self.catalog.start() }
    /// Immediate snapshot; discovery never runs on the event-tap/UI thread.
    func currentWindows() -> [WindowItem] {
        if CommandLine.arguments.contains("--diagnose-windows") { return Self.catalog.diagnose() }
        Self.catalog.start()
        return Self.catalog.snapshot()
    }
    var cachedWindows: [WindowItem] { Self.catalog.snapshot() }
    func refresh() { Self.catalog.refresh() }
    @MainActor func focusedWindow(excludingTransientWindows: Bool = false, completion: @escaping @MainActor @Sendable (WindowItem?) -> Void) {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { completion(nil); return }
        Self.catalog.focusedWindow(pid: pid, excludingTransientWindows: excludingTransientWindows) { item in
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { completion(nil); return }
            completion(item)
        }
    }
    func windowNumber(for window: WindowItem) -> CGWindowID? { Self.catalog.number(for: window.id) }
    @MainActor func activate(_ window: WindowItem) {
        NSRunningApplication(processIdentifier: window.processIdentifier)?.unhide()
        NSRunningApplication(processIdentifier: window.processIdentifier)?.activate()
        Self.catalog.activate(window)
    }
}

private final class WindowCatalog: @unchecked Sendable {
    private struct Target {
        let id: UInt32
        let pid: pid_t
        let element: AXUIElement
        let item: WindowItem
        let number: CGWindowID?
    }
    private let queue = DispatchQueue(label: "com.sagarsarkale.cmdamn.window-catalog", qos: .userInitiated)
    private let lock = NSLock()
    private var cache: [WindowItem] = []
    private var numbers: [UInt32: CGWindowID] = [:]
    private var started = false
    // Remaining state is confined to queue.
    private var targets: [Target] = []
    private var nextID: UInt32 = 1
    private struct NativeIdentity: Hashable { let pid: pid_t; let number: CGWindowID }
    private var knownWindowIDs: [NativeIdentity: UInt32] = [:]
    private let sessionIdentifier = UUID().uuidString
    private var recency: [UInt32] = []
    private var timer: DispatchSourceTimer?
    private let otherDesktops = OtherDesktopWindows()

    func start() {
        lock.lock()
        let shouldStart = !started
        started = true
        lock.unlock()
        guard shouldStart else { return }
        queue.async { [self] in
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .seconds(1))
            timer.setEventHandler { [weak self] in self?.collect() }
            self.timer = timer
            timer.resume()
        }
    }
    func snapshot() -> [WindowItem] { lock.lock(); defer { lock.unlock() }; return cache }
    func number(for id: UInt32) -> CGWindowID? { lock.lock(); defer { lock.unlock() }; return numbers[id] }
    func refresh() { queue.async { [weak self] in self?.collect() } }
    func diagnose() -> [WindowItem] {
        queue.sync { collect(diagnostics: true) }
        return snapshot()
    }
    func focusedWindow(pid: pid_t, excludingTransientWindows: Bool, completion: @escaping @MainActor @Sendable (WindowItem?) -> Void) {
        queue.async { [self] in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            var focused: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused)
            // Resolve the actual AX element, never a cached MRU/title guess. An app
            // may have changed its focused sibling since the last catalog refresh.
            let focusedElement: AXUIElement?
            if let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() { focusedElement = unsafeDowncast(focused, to: AXUIElement.self) }
            else { focusedElement = nil }
            let permitsFocus: Bool
            if excludingTransientWindows, let element = focusedElement {
                let subrole = string(kAXSubroleAttribute, element)
                permitsFocus = string(kAXRoleAttribute, element) == kAXWindowRole as String
                    && (subrole.isEmpty || subrole == kAXStandardWindowSubrole as String)
            } else { permitsFocus = true }
            let item = status == .success && permitsFocus ? targets.first(where: { target in
                guard target.pid == pid, let focused else { return false }
                return CFEqual(target.element, focused)
            })?.item : nil
            Task { @MainActor in completion(item) }
        }
    }
    func activate(_ window: WindowItem) {
        promoteCachedWindow(window.id)
        queue.async { [self] in
            // Never guess by title: duplicate titles are separate AX elements.
            guard let target = targets.first(where: { $0.id == window.id && $0.pid == window.processIdentifier }) else { return }
            // Update queue-owned recency before potentially slow AX calls so the
            // next rapid switch uses the newly focused window as the MRU head.
            recordFocus(target.id)
            AXUIElementSetAttributeValue(target.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            AXUIElementPerformAction(target.element, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(target.element, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(target.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        }
    }
    private func promoteCachedWindow(_ id: UInt32) {
        lock.lock()
        defer { lock.unlock() }
        guard let selected = cache.first(where: { $0.id == id }) else { return }
        let ordered = [selected] + cache.filter { $0.id != id }
        cache = ordered.enumerated().map { index, item in
            WindowItem(
                id: item.id,
                processIdentifier: item.processIdentifier,
                applicationName: item.applicationName,
                title: item.title,
                lastSeenOrder: index,
                sessionIdentifier: item.sessionIdentifier,
                windowNumber: item.windowNumber
            )
        }
    }
    private func collect(diagnostics: Bool = false) {
        let trusted = AXIsProcessTrusted()
        if diagnostics { print("AX trusted: \(trusted)") }
        guard trusted else { publish([]); return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let descriptions = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        let applications = NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier != ownPID && $0.activationPolicy == .regular && !$0.isTerminated
        }
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var discovered: [Target] = []
        var focusedID: UInt32?
        for application in applications {
            let pid = application.processIdentifier
            let appElement = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appElement, 0.15)
            var rawWindows: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &rawWindows)
            if diagnostics { print("AX \(application.localizedName ?? "App"): status \(status.rawValue)") }
            // Some apps return noValue instead of an empty list when every
            // window is on another desktop. Recovery must still run in that case.
            var windows = rawWindows as? [AXUIElement] ?? []
            var focusedWindow: CFTypeRef?
            if pid == frontPID { AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow) }
            // AXWindows is a current-Space view in some apps. Preserve known
            // elements across successful-but-partial reads, and use WindowServer's
            // all-Space inventory to acquire windows not seen since launch.
            let candidates = Set(descriptions.compactMap { info -> CGWindowID? in
                guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                      (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                      let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                      otherDesktops.hasDesktop(number) != false else { return nil }
                return number
            })
            for target in targets where target.pid == pid && !windows.contains(where: { CFEqual($0, target.element) }) {
                var role: CFTypeRef?
                let validity = AXUIElementCopyAttributeValue(target.element, kAXRoleAttribute as CFString, &role)
                if validity == .cannotComplete {
                    discovered.append(target)
                } else if role as? String == kAXWindowRole as String {
                    windows.append(target.element)
                }
            }
            for key in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
                var value: CFTypeRef?
                if AXUIElementCopyAttributeValue(appElement, key as CFString, &value) == .success,
                   let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
                    let element = unsafeDowncast(value, to: AXUIElement.self)
                    if !windows.contains(where: { CFEqual($0, element) }) { windows.append(element) }
                }
            }
            let knownNumbers = Set(windows.compactMap { otherDesktops.number(for: $0) })
            let recovered = otherDesktops.recover(pid: pid, missing: candidates.subtracting(knownNumbers), budget: diagnostics ? 0.25 : 0.05)
            windows.append(contentsOf: recovered)
            if diagnostics { print("  published/cached AX: \(windows.count - recovered.count), CG candidates: \(candidates.count), recovered: \(recovered.count)") }
            for element in windows {
                AXUIElementSetMessagingTimeout(element, 0.15)
                let role = string(kAXRoleAttribute, element)
                let subrole = string(kAXSubroleAttribute, element)
                guard role == kAXWindowRole as String,
                      subrole.isEmpty || subrole == kAXStandardWindowSubrole as String || subrole == kAXDialogSubrole as String else { continue }
                let title = string(kAXTitleAttribute, element).trimmingCharacters(in: .whitespacesAndNewlines)
                let existingElement = targets.first { $0.pid == pid && CFEqual($0.element, element) }
                let discoveredNumber = cgNumber(pid: pid, element: element, title: title,
                    knownNumber: existingElement?.number, descriptions: descriptions)
                let existing = existingElement ?? targets.first {
                    $0.pid == pid && discoveredNumber != nil && $0.number == discoveredNumber
                }
                // A transient CG ambiguity must not erase a previously proven
                // native identity while the same AX window is still present.
                let number = discoveredNumber ?? existing?.number
                let nativeIdentity = number.map { NativeIdentity(pid: pid, number: $0) }
                let id: UInt32
                if let existing { id = existing.id }
                else if let nativeIdentity, let known = knownWindowIDs[nativeIdentity] { id = known }
                else { id = nextID; nextID &+= 1 }
                if let nativeIdentity { knownWindowIDs[nativeIdentity] = id }
                let item = WindowItem(id: id, processIdentifier: pid, applicationName: application.localizedName ?? "App",
                    title: title.isEmpty ? (application.localizedName ?? "Window") : title, lastSeenOrder: 0,
                    sessionIdentifier: sessionIdentifier, windowNumber: number)
                discovered.append(Target(id: id, pid: pid, element: element, item: item, number: number))
                if let focusedWindow, CFEqual(element, focusedWindow) { focusedID = id }
            }
        }
        var seenTargetIDs: Set<UInt32> = []
        discovered = discovered.filter { seenTargetIDs.insert($0.id).inserted }
        targets = discovered
        let runningPIDs = Set(applications.map(\.processIdentifier))
        otherDesktops.prune(runningPIDs: runningPIDs)
        knownWindowIDs = knownWindowIDs.filter { runningPIDs.contains($0.key.pid) }
        recency.removeAll { id in !discovered.contains(where: { $0.id == id }) }
        if let focusedID { recordFocus(focusedID) }
        let cgOrder = descriptions.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
        targets.sort { left, right in
            let l = recency.firstIndex(of: left.id) ?? Int.max
            let r = recency.firstIndex(of: right.id) ?? Int.max
            if l != r { return l < r }
            let lc = left.number.flatMap { cgOrder.firstIndex(of: $0) } ?? Int.max
            let rc = right.number.flatMap { cgOrder.firstIndex(of: $0) } ?? Int.max
            return lc == rc ? left.id < right.id : lc < rc
        }
        publish(targets.enumerated().map { index, target in
            WindowItem(id: target.id, processIdentifier: target.pid, applicationName: target.item.applicationName,
                title: target.item.title, lastSeenOrder: index, sessionIdentifier: sessionIdentifier, windowNumber: target.number)
        })
        if diagnostics { print("Discovered \(targets.count) windows") }
    }
    private func recordFocus(_ id: UInt32) { recency.removeAll { $0 == id }; recency.insert(id, at: 0) }
    private func publish(_ items: [WindowItem]) {
        let mapped = Dictionary(targets.compactMap { target in target.number.map { (target.id, $0) } }, uniquingKeysWith: { first, _ in first })
        lock.lock(); cache = items; numbers = mapped; lock.unlock()
    }
    private func string(_ key: String, _ element: AXUIElement) -> String {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &raw) == .success else { return "" }
        return raw as? String ?? ""
    }
    /// Prefer the native AX identity; the public fallback accepts only unambiguous bounds/title matches.
    private func cgNumber(pid: pid_t, element: AXUIElement, title: String, knownNumber: CGWindowID?, descriptions: [[String: Any]]) -> CGWindowID? {
        if let number = otherDesktops.number(for: element) { return number }
        // Closing an overlapping sibling changes which bounds/title match is
        // unique. Keep the same AX element's known number before guessing again.
        if let knownNumber { return knownNumber }
        var position: CFTypeRef?
        var size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &dimensions) else { return nil }
        let matches = descriptions.filter {
            guard ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds = $0[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return abs(rect.minX - origin.x) < 2 && abs(rect.minY - origin.y) < 2
                && abs(rect.width - dimensions.width) < 2 && abs(rect.height - dimensions.height) < 2
        }
        if matches.count == 1 { return (matches[0][kCGWindowNumber as String] as? NSNumber)?.uint32Value }
        // Same-sized browser windows often overlap exactly. A public CG title,
        // when available, can disambiguate them; never pick by position alone.
        let titledMatches = matches.filter { !title.isEmpty && $0[kCGWindowName as String] as? String == title }
        guard titledMatches.count == 1 else { return nil }
        return (titledMatches[0][kCGWindowNumber as String] as? NSNumber)?.uint32Value
    }
}
