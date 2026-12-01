import CoreGraphics
@preconcurrency import ApplicationServices

/// Read-only permission state. Taking a snapshot never opens a system prompt.
struct PermissionStatus {
    let accessibility: Bool
    let inputMonitoring: Bool
    let shortcutsReady: Bool

    var isReady: Bool { accessibility && shortcutsReady }

    static func snapshot(shortcutsReady: Bool = false) -> PermissionStatus {
        PermissionStatus(
            accessibility: AXIsProcessTrusted(),
            inputMonitoring: CGPreflightListenEventAccess(),
            shortcutsReady: shortcutsReady
        )
    }
}
