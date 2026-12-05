import AppKit
import CmdamnCore
import Darwin

/// Location is presentation metadata: native desktops never change virtual workspace membership.
@MainActor
enum WindowLocation {
    struct Label {
        let desktop: String?
        let displayName: String?
        let isExternal: Bool

        var monitor: String? {
            displayName.map { isExternal ? "External · \($0)" : "Built-in display" }
        }

        var detail: String {
            [desktop, displayName.map { isExternal ? "External · \($0)" : $0 }]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    struct Space {
        let id: UInt64
        let desktop: Int?
    }

    static func spaces(from displays: [[String: Any]]) -> [Space] {
        var result: [Space] = []
        var desktop = 0
        for display in displays {
            for space in display["Spaces"] as? [[String: Any]] ?? [] {
                guard let id = (space["ManagedSpaceID"] as? NSNumber)?.uint64Value,
                      let type = (space["type"] as? NSNumber)?.intValue else { continue }
                if type == 0 { desktop += 1 }
                result.append(.init(id: id, desktop: type == 0 ? desktop : nil))
            }
        }
        return result
    }

    static func desktopLabel(spaceIDs: [UInt64], spaces: [Space]) -> String? {
        let matches = spaces.filter { spaceIDs.contains($0.id) }
        guard !matches.isEmpty else { return nil }
        let desktops = matches.compactMap(\.desktop)
        if desktops.isEmpty { return "Full screen" }
        if desktops.count > 1 { return "Desktops " + desktops.map(String.init).joined(separator: ", ") }
        return "Desktop \(desktops[0])"
    }

    static func labels(for windows: [WindowItem]) -> [UInt32: Label] {
        let api = SpaceReader.shared
        let spaces = api.spaces()
        let descriptions = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]]) ?? []
        let screens = NSScreen.screens
        var result: [UInt32: Label] = [:]
        for window in windows {
            guard let number = window.windowNumber else { continue }
            let desktop = desktopLabel(spaceIDs: api.spaceIDs(for: number), spaces: spaces)
            var displayName: String?
            var isExternal = false
            // CG bounds use the same top-left coordinate system as CGDisplayBounds.
            // Choose the display containing most of a spanning window, never the pointer's display.
            if let info = descriptions.first(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == number }),
               let bounds = info[kCGWindowBounds as String] as? [String: Any],
               let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) {
                let overlaps = screens.compactMap { screen -> (NSScreen, CGDirectDisplayID, CGFloat)? in
                    guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return nil }
                    let overlap = rect.intersection(CGDisplayBounds(id))
                    guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { return nil }
                    return (screen, id, overlap.width * overlap.height)
                }
                if let (screen, id, _) = overlaps.max(by: { $0.2 < $1.2 }) {
                    isExternal = CGDisplayIsBuiltin(id) == 0
                    displayName = screen.localizedName
                }
            }
            if desktop != nil || displayName != nil {
                result[window.id] = Label(desktop: desktop, displayName: displayName, isExternal: isExternal)
            }
        }
        return result
    }

    static func runChecks() {
        let spaces = spaces(from: [
            ["Spaces": [["ManagedSpaceID": 10, "type": 0], ["ManagedSpaceID": 11, "type": 4]]],
            ["Spaces": [["ManagedSpaceID": 20, "type": 0], ["type": 0]]],
        ])
        precondition(spaces.count == 3, "Malformed entries must not create desktop numbers")
        precondition(desktopLabel(spaceIDs: [20], spaces: spaces) == "Desktop 2")
        precondition(desktopLabel(spaceIDs: [11], spaces: spaces) == "Full screen")
        precondition(desktopLabel(spaceIDs: [20, 10], spaces: spaces) == "Desktops 1, 2")
        precondition(desktopLabel(spaceIDs: [99], spaces: spaces) == nil, "Unknown locations must never be guessed")
        precondition(desktopLabel(spaceIDs: [], spaces: spaces) == nil)
    }
}

/// macOS has no public API for a window's Mission Control desktop. Resolve the
/// read-only SkyLight calls at runtime so missing symbols degrade to monitor labels.
@MainActor
private final class SpaceReader {
    static let shared = SpaceReader()
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopyDisplays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopySpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private let handle: UnsafeMutableRawPointer?
    private let connection: Connection?
    private let copyDisplays: CopyDisplays?
    private let copySpaces: CopySpaces?

    private init() {
        let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_LOCAL)
        handle = library
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            guard let library, let address = dlsym(library, name) else { return nil }
            return unsafeBitCast(address, to: type)
        }
        connection = symbol("SLSMainConnectionID", as: Connection.self)
        copyDisplays = symbol("SLSCopyManagedDisplaySpaces", as: CopyDisplays.self)
        copySpaces = symbol("SLSCopySpacesForWindows", as: CopySpaces.self)
    }

    func spaces() -> [WindowLocation.Space] {
        guard let connection, let copyDisplays,
              let displays = copyDisplays(connection())?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return WindowLocation.spaces(from: displays)
    }

    func spaceIDs(for window: CGWindowID) -> [UInt64] {
        guard let connection, let copySpaces,
              let ids = copySpaces(connection(), 0x7, [NSNumber(value: window)] as CFArray)?.takeRetainedValue() as? [NSNumber] else { return [] }
        return ids.map(\.uint64Value)
    }
}
