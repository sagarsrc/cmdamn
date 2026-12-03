import CoreGraphics
import Foundation

/// Stored separately from the older preset menus. Number bindings use the recorded
/// modifier chord with every number-row key, keeping saved workspace slots stable.
struct ShortcutBinding: Codable, Equatable, Sendable {
    var keyCode: Int64
    var modifiers: UInt64
    var rightCommand: Bool = false
    var enabled: Bool = true
    var rightOption: Bool = false
    var gesture: Gesture?

    enum Gesture: String, Codable, Sendable { case doubleTapRightCommand }

    static let modifierMask: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
    var flags: CGEventFlags { CGEventFlags(rawValue: modifiers) }

    func matches(code: Int64, flags incoming: CGEventFlags, rightDown: Bool, leftDown: Bool, numbers: Bool = false, allowReverse: Bool = false, rightOptionDown: Bool = false, leftOptionDown: Bool = false) -> Bool {
        guard gesture == nil, enabled, numbers ? workspaceNumber(forKeyCode: code) != nil : code == keyCode else { return false }
        var actual = incoming.intersection(Self.modifierMask)
        if allowReverse { actual.remove(.maskShift) }
        guard actual == flags else { return false }
        return (!rightCommand || (rightDown && !leftDown))
            && (!rightOption || (rightOptionDown && !leftOptionDown))
    }

    func held(in incoming: CGEventFlags, rightDown: Bool, rightOptionDown: Bool = false) -> Bool {
        let heldFlags = flags.subtracting(.maskShift)
        return !heldFlags.isEmpty && incoming.intersection(heldFlags) == heldFlags && (!rightCommand || rightDown) && (!rightOption || rightOptionDown)
    }

    var title: String {
        guard enabled else { return "Disabled" }
        if gesture == .doubleTapRightCommand { return "Double-tap Right Cmd, then 1–9 / 0" }
        var parts: [String] = []
        if flags.contains(.maskControl) { parts.append("Control") }
        if flags.contains(.maskAlternate) { parts.append(rightOption ? "Right Option" : "Option") }
        if flags.contains(.maskShift) { parts.append("Shift") }
        if flags.contains(.maskCommand) { parts.append(rightCommand ? "Right Cmd" : "Cmd") }
        parts.append(Self.keyNames[keyCode] ?? "Key \(keyCode)")
        return parts.joined(separator: " + ")
    }

    /// Compact display only; JSON and accessibility retain readable names.
    var symbolTitle: String {
        guard enabled else { return "Record Shortcut" }
        if gesture == .doubleTapRightCommand { return "Right ⌘ ×2 → 0–9" }
        var result = ""
        if flags.contains(.maskControl) { result += "⌃" }
        if flags.contains(.maskAlternate) { result += rightOption ? "Right ⌥" : "⌥" }
        if flags.contains(.maskShift) { result += "⇧" }
        if flags.contains(.maskCommand) { result += rightCommand ? "Right ⌘" : "⌘" }
        let symbols: [Int64: String] = [36: "↩", 48: "⇥", 51: "⌫", 53: "⎋", 123: "←", 124: "→", 125: "↓", 126: "↑"]
        return result + (symbols[keyCode] ?? Self.keyNames[keyCode] ?? "Key \(keyCode)")
    }

    static let keyNames: [Int64: String] = [0:"A", 1:"S", 2:"D", 3:"F", 4:"H", 5:"G", 6:"Z", 7:"X", 8:"C", 9:"V", 11:"B", 12:"Q", 13:"W", 14:"E", 15:"R", 16:"Y", 17:"T", 18:"1", 19:"2", 20:"3", 21:"4", 22:"6", 23:"5", 24:"=", 25:"9", 26:"7", 27:"-", 28:"8", 29:"0", 30:"]", 31:"O", 32:"U", 33:"[", 34:"I", 35:"P", 36:"Return", 37:"L", 38:"J", 39:"'", 40:"K", 41:";", 42:"\\", 43:",", 44:"/", 45:"N", 46:"M", 47:".", 48:"Tab", 49:"Space", 50:"`", 51:"Delete", 53:"Escape", 123:"Left", 124:"Right", 125:"Down", 126:"Up", 122:"F1", 120:"F2", 99:"F3", 118:"F4", 96:"F5", 97:"F6", 98:"F7", 100:"F8", 101:"F9", 109:"F10", 103:"F11", 111:"F12", 105:"F13", 107:"F14", 113:"F15", 106:"F16", 64:"F17", 79:"F18", 80:"F19", 90:"F20"]

    static func keyCode(forName text: String) -> Int64? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let known = keyNames.first(where: { $0.value.lowercased() == normalized })?.key { return known }
        guard normalized.hasPrefix("key "), let code = Int64(normalized.dropFirst(4)), (0...127).contains(code) else { return nil }
        return code
    }

    static func parse(_ text: String) -> ShortcutBinding? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "disabled" { return ShortcutBinding(keyCode: 0, modifiers: 0, enabled: false) }
        if text == "Double-tap Right Cmd, then 1–9 / 0" {
            return ShortcutBinding(keyCode: 18, modifiers: 0, gesture: .doubleTapRightCommand)
        }
        var flags: CGEventFlags = []
        var right = false
        var rightAlt = false
        var code: Int64?
        for raw in text.components(separatedBy: "+") {
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch token {
            case "cmd", "command", "⌘": flags.insert(.maskCommand)
            case "right cmd", "right command", "right ⌘": flags.insert(.maskCommand); right = true
            case "option", "alt", "⌥": flags.insert(.maskAlternate)
            case "right option", "right alt", "right ⌥": flags.insert(.maskAlternate); rightAlt = true
            case "control", "ctrl", "⌃": flags.insert(.maskControl)
            case "shift", "⇧": flags.insert(.maskShift)
            default:
                guard code == nil, let key = keyCode(forName: token) else { return nil }
                code = key
            }
        }
        guard let code, !flags.isEmpty else { return nil }
        return ShortcutBinding(keyCode: code, modifiers: flags.rawValue, rightCommand: right, rightOption: rightAlt)
    }
}


func workspaceNumber(forKeyCode code: Int64) -> Int? {
    [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9, 29: 0][code]
}

// Older saved bindings predate side-specific Option support.
extension ShortcutBinding {
    private enum CodingKeys: String, CodingKey {
        case keyCode, modifiers, rightCommand, enabled, rightOption, gesture
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = try values.decode(Int64.self, forKey: .keyCode)
        modifiers = try values.decode(UInt64.self, forKey: .modifiers)
        rightCommand = try values.decodeIfPresent(Bool.self, forKey: .rightCommand) ?? false
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        rightOption = try values.decodeIfPresent(Bool.self, forKey: .rightOption) ?? false
        gesture = try values.decodeIfPresent(Gesture.self, forKey: .gesture)
    }
}
