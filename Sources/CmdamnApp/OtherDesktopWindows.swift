import AppKit
@preconcurrency import ApplicationServices
import Darwin

/// Queue-confined, read-only recovery for windows omitted from AXWindows on
/// inactive Spaces. Never switches desktops or moves a user's windows.
final class OtherDesktopWindows {
    private typealias WindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> Int32
    private typealias RemoteElement = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private let library: UnsafeMutableRawPointer?
    private let windowNumber: WindowNumber?
    private let remoteElement: RemoteElement?
    private let spaceLibrary: UnsafeMutableRawPointer?
    private let connection: Connection?
    private let copySpaces: CopySpaces?
    private struct Sweep {
        var next: UInt64 = 0
        var limit: UInt64 = 32_768
    }
    private var sweeps: [pid_t: Sweep] = [:]

    init() {
        let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY | RTLD_LOCAL)
        library = handle
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let handle, let address = dlsym(handle, name) else { return nil }
            return unsafeBitCast(address, to: type)
        }
        windowNumber = symbol("_AXUIElementGetWindow", as: WindowNumber.self)
        remoteElement = symbol("_AXUIElementCreateWithRemoteToken", as: RemoteElement.self)
        let skylight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_LOCAL)
        spaceLibrary = skylight
        connection = skylight.flatMap { dlsym($0, "SLSMainConnectionID") }.map { unsafeBitCast($0, to: Connection.self) }
        copySpaces = skylight.flatMap { dlsym($0, "SLSCopySpacesForWindows") }.map { unsafeBitCast($0, to: CopySpaces.self) }
    }

    func number(for element: AXUIElement) -> CGWindowID? {
        var number: CGWindowID = 0
        guard windowNumber?(element, &number) == AXError.success.rawValue, number != 0 else { return nil }
        return number
    }

    func hasDesktop(_ number: CGWindowID) -> Bool? {
        guard let connection, let copySpaces,
              let spaces = copySpaces(connection(), 0x7, [NSNumber(value: number)] as CFArray)?.takeRetainedValue() else { return nil }
        return CFArrayGetCount(spaces) > 0
    }

    func recover(pid: pid_t, missing: Set<CGWindowID>, budget: TimeInterval) -> [AXUIElement] {
        guard !missing.isEmpty, let remoteElement, windowNumber != nil else { return [] }
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        var remaining = missing
        var found: [AXUIElement] = []
        var sweep = sweeps[pid] ?? Sweep()
        // The remote AX token is a 20-byte ABI structure: PID at offset 0,
        // Cocoa marker at offset 8, UInt64 element identifier at offset 12.
        var token = Data(count: 20)
        token.withUnsafeMutableBytes { bytes in
            bytes.storeBytes(of: pid, toByteOffset: 0, as: pid_t.self)
            bytes.storeBytes(of: UInt32(0x636f636f), toByteOffset: 8, as: UInt32.self)
        }
        while !remaining.isEmpty, ProcessInfo.processInfo.systemUptime < deadline {
            token.withUnsafeMutableBytes { bytes in
                // Offset 12 is not aligned to UInt64. Copy the bytes instead.
                var identifier = sweep.next
                withUnsafeBytes(of: &identifier) { source in
                    bytes.baseAddress!.advanced(by: 12).copyMemory(from: source.baseAddress!, byteCount: 8)
                }
            }
            sweep.next += 1
            if sweep.next >= sweep.limit {
                sweep.next = 0
                sweep.limit = min(sweep.limit, UInt64.max / 2) * 2
            }
            guard let element = remoteElement(token as CFData)?.takeRetainedValue() else { continue }
            AXUIElementSetMessagingTimeout(element, 0.01)
            guard let id = number(for: element), remaining.contains(id) else { continue }
            var role: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
                  role as? String == kAXWindowRole as String else { continue }
            // Descendants report their containing window number too; only an
            // actual AXWindow may become an activation target.
            AXUIElementSetMessagingTimeout(element, 0.15)
            found.append(element)
            remaining.remove(id)
        }
        sweeps[pid] = remaining.isEmpty ? nil : sweep
        return found
    }

    func prune(runningPIDs: Set<pid_t>) {
        sweeps = sweeps.filter { runningPIDs.contains($0.key) }
    }
}
