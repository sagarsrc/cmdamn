import CoreGraphics

/// Two Right Command taps followed by a number. The number may overlap the
/// second press so fast input cannot fall through to workspace switching.
/// Event timestamps make timeouts independent of the main run loop.
struct WorkspaceMoveGesture {
    enum Result: Equatable {
        case passThrough, armed, cancel, move(Int)
    }
    static let tapDuration: Double = 0.3
    static let doubleTapInterval: Double = 0.35
    static let destinationTimeout: Double = 1.5
    private var pressedAt: Double?
    private var firstReleasedAt: Double?
    private var secondTap = false
    private var armedUntil: Double?

    mutating func reset() { self = Self() }

    mutating func process(type: CGEventType, code: Int64, flags: CGEventFlags, time: Double) -> Result {
        let modifiers = flags.intersection(ShortcutBinding.modifierMask)
        if type == .keyDown, modifiers == .maskCommand, secondTap,
           let down = pressedAt, time >= down, time - down <= Self.tapDuration,
           let number = workspaceNumber(forKeyCode: code) {
            reset()
            return .move(number)
        }
        if let deadline = armedUntil {
            if time > deadline { reset() }
            else if type == .keyDown {
                reset()
                if modifiers.isEmpty, code == 53 { return .cancel }
                if modifiers.isEmpty, let number = workspaceNumber(forKeyCode: code) { return .move(number) }
                return .passThrough
            } else if type != .keyUp {
                reset()
            }
        }
        if type == .flagsChanged, code == 54 {
            if modifiers == .maskCommand {
                secondTap = firstReleasedAt.map { time >= $0 && time - $0 <= Self.doubleTapInterval } ?? false
                pressedAt = time
                firstReleasedAt = nil
            } else if modifiers.isEmpty, let down = pressedAt,
                      time >= down, time - down <= Self.tapDuration {
                pressedAt = nil
                if secondTap {
                    firstReleasedAt = nil
                    secondTap = false
                    armedUntil = time + Self.destinationTimeout
                    return .armed
                }
                firstReleasedAt = time
            } else { reset() }
        } else if type != .keyUp {
            // Any intervening key, another modifier, or mouse click cancels.
            reset()
        }
        return .passThrough
    }
}
