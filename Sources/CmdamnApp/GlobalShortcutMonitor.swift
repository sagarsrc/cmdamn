import AppKit

final class GlobalShortcutMonitor: @unchecked Sendable {
    var onAction: (@MainActor (ShortcutAction, UInt64) -> Void)?
    private(set) var generation: UInt64 = 0
    var hasActiveCycle: Bool { observedCommandCycle || observedWorkspaceCycle || observedUncategorizedCycle }

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let preferences: ShortcutPreferences
    private let actionDelivery: ((ShortcutAction) -> Void)?
    private var commandCycleBinding: ShortcutBinding?
    private var observedCommandCycle = false
    private var observedUncategorizedCycle = false
    private var uncategorizedCycleBinding: ShortcutBinding?
    private var workspaceCycleBinding: ShortcutBinding?
    private var observedWorkspaceCycle = false
    var allowsWorkspaceNavigation = false
    private var rightCommandDown = false
    private var leftCommandDown = false
    private var rightOptionDown = false
    private var leftOptionDown = false
    private var moveGesture = WorkspaceMoveGesture()
    private var consumedMoveKey: Int64?
    var isPresenting = false
    var capturesTyping = false
    private var attemptedCreation = false

    init(preferences: ShortcutPreferences = .shared, actionDelivery: ((ShortcutAction) -> Void)? = nil) {
        self.preferences = preferences
        self.actionDelivery = actionDelivery
    }

    func start(retry: Bool = false) -> Bool {
        if let eventTap {
            if !CGEvent.tapIsEnabled(tap: eventTap) { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return CGEvent.tapIsEnabled(tap: eventTap)
        }
        guard retry || !attemptedCreation else { return false }
        attemptedCreation = true
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.keyUp.rawValue)
            | CGEventMask(1 << CGEventType.flagsChanged.rawValue)
            | CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
            | CGEventMask(1 << CGEventType.rightMouseDown.rawValue)
            | CGEventMask(1 << CGEventType.otherMouseDown.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: globalShortcutCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if isPresenting { deliver(.cancel) }
        endPresentation()
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let eventTap { CFMachPortInvalidate(eventTap) }
        runLoopSource = nil
        eventTap = nil
        attemptedCreation = false
        moveGesture.reset()
        consumedMoveKey = nil
        rightCommandDown = false
        leftCommandDown = false
        rightOptionDown = false
        leftOptionDown = false
    }

    func process(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if isPresenting { endPresentation(); deliver(.cancel) }
            moveGesture.reset()
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        if preferences.isRecording {
            if isPresenting { endPresentation(); deliver(.cancel) }
            moveGesture.reset()
            return Unmanaged.passUnretained(event)
        }
        let flags = event.flags
        let commandDown = flags.contains(.maskCommand)
        let optionDown = flags.contains(.maskAlternate)
        let code = event.getIntegerValueField(.keyboardEventKeycode)

        if let consumed = consumedMoveKey, code == consumed, type == .keyDown || type == .keyUp {
            if type == .keyUp { consumedMoveKey = nil }
            return nil
        }
        let moveBinding = preferences.binding(.moveWindow)
        if moveBinding.enabled, moveBinding.gesture == .doubleTapRightCommand, !isPresenting {
            switch moveGesture.process(type: type, code: code, flags: flags, time: Double(event.timestamp) / 1_000_000_000) {
            case .move(let number):
                consumedMoveKey = code
                deliver(.moveFocusedWindowToWorkspaceNumber(number))
                return nil
            case .cancel: return nil
            case .armed, .passThrough: break
            }
        } else { moveGesture.reset() }

        if type == .flagsChanged {
            if code == 54 { rightCommandDown = commandDown ? !rightCommandDown : false }
            if code == 55 { leftCommandDown = commandDown ? !leftCommandDown : false }
            if code == 61 { rightOptionDown = optionDown ? !rightOptionDown : false }
            if code == 58 { leftOptionDown = optionDown ? !leftOptionDown : false }
            if !optionDown { rightOptionDown = false; leftOptionDown = false }
            if !commandDown {
                rightCommandDown = false
                leftCommandDown = false
            }
            if observedWorkspaceCycle, let binding = workspaceCycleBinding,
               !binding.held(in: flags, rightDown: rightCommandDown, rightOptionDown: rightOptionDown) {
                endPresentation()
                deliver(.workspaceModifierReleased)
            }
            if observedUncategorizedCycle, let binding = uncategorizedCycleBinding, !binding.held(in: flags, rightDown: rightCommandDown, rightOptionDown: rightOptionDown) {
                observedUncategorizedCycle = false
                uncategorizedCycleBinding = nil
                endPresentation()
                deliver(.uncategorizedModifierReleased)
            }
            let commandReleased = observedCommandCycle && !(commandCycleBinding?.held(in: flags, rightDown: rightCommandDown, rightOptionDown: rightOptionDown) ?? commandDown)
            if commandReleased { endPresentation() }
            if commandReleased { deliver(.commandReleased) }
            return Unmanaged.passUnretained(event)
        }

        if isPresenting {
            if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
                deliver(.cancelWorkspaceCycleIfOutside)
            }
            if type == .keyDown {
                if code == 53 { endPresentation(); deliver(.cancel); return nil }
                if code == 36 || code == 76 { endPresentation(); deliver(.commit); return nil }
                if allowsWorkspaceNavigation, code == 123 || code == 124 {
                    deliver(.cycleWorkspaces(code == 123))
                    return nil
                }
            }
        }

        // Command-comma belongs to Cmdamn only inside a held window cycle.
        // Handle it before printable search input, and end the cycle so releasing
        // Command cannot commit a window while Settings is opening.
        if type == .keyDown, code == 43, isPresenting, observedCommandCycle,
           flags.intersection(ShortcutBinding.modifierMask) == .maskCommand {
            endPresentation()
            deliver(.manageWorkspaces)
            return nil
        }

        if type == .keyDown, let number = workspaceNumber(forKeyCode: code) {
            if commandDown, !optionDown, observedCommandCycle, isPresenting,
               !flags.contains(.maskShift),
               !flags.contains(.maskControl) {
                deliver(.selectWorkspaceNumber(number, continueWindowCycle: true))
                return nil
            }
        }

        if type == .keyDown {
            for command in ShortcutCommand.allCases {
                let binding = preferences.binding(command)
                guard binding.matches(code: code, flags: flags,
                    rightDown: rightCommandDown, leftDown: leftCommandDown,
                    numbers: command.isNumberFamily, allowReverse: command.isCycle,
                    rightOptionDown: rightOptionDown, leftOptionDown: leftOptionDown) else { continue }
                route(command: command, binding: binding, code: code, flags: flags)
                return nil
            }
        }

        if type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == 53, isPresenting {
            deliver(.cancel)
            return nil
        }

        if type == .keyDown, code == 50, commandDown, !optionDown, !flags.contains(.maskControl) {
            if !observedCommandCycle { generation &+= 1 }
            observedCommandCycle = true
            commandCycleBinding = ShortcutCommand.cycleWindows.defaultBinding
            isPresenting = true
            capturesTyping = true
            allowsWorkspaceNavigation = false
            deliver(.cycleApp(flags.contains(.maskShift)))
            return nil
        }
        if type == .keyDown, isPresenting {
            if code == 48 { deliver(.move(flags.contains(.maskShift) ? -1 : 1)); return nil }
            if [123, 124, 125, 126].contains(code) { deliver(.move(code == 124 || code == 125 ? 1 : -1)); return nil }
            if code == 36 || code == 76 { deliver(.commit); return nil }
            if code == 49 && flags.contains(.maskControl) { deliver(.toggleScope); return nil }
            if capturesTyping {
                if code == 51 { deliver(.deleteCharacter); return nil }
                if let text = NSEvent(cgEvent: event)?.charactersIgnoringModifiers,
                   !text.isEmpty, text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) {
                    deliver(.typeText(text))
                    return nil
                }
            }
        }

        return Unmanaged.passUnretained(event)
    }

    private func route(command: ShortcutCommand, binding: ShortcutBinding, code: Int64, flags: CGEventFlags) {
        let backward = flags.contains(.maskShift)
        switch command.definition.behavior {
        case .windowCycle:
            if !observedCommandCycle { generation &+= 1 }
            observedCommandCycle = true
            commandCycleBinding = binding
            isPresenting = true
            capturesTyping = true
            allowsWorkspaceNavigation = true
            deliver(backward ? .cycleBackward : .cycleForward)
        case .workspaceCycle:
            if !observedWorkspaceCycle { generation &+= 1 }
            observedWorkspaceCycle = true
            workspaceCycleBinding = binding
            allowsWorkspaceNavigation = true
            isPresenting = true
            capturesTyping = true
            deliver(.cycleWorkspaces(backward))
        case .uncategorizedCycle:
            if !observedUncategorizedCycle { generation &+= 1 }
            observedUncategorizedCycle = true
            uncategorizedCycleBinding = binding
            isPresenting = true
            capturesTyping = true
            allowsWorkspaceNavigation = false
            deliver(.cycleUncategorized(backward))
        case .selectWorkspaceNumber:
            if let number = workspaceNumber(forKeyCode: code) {
                deliver(.selectWorkspaceNumber(number, continueWindowCycle: false))
            }
        case .moveWindowToWorkspaceNumber:
            if let number = workspaceNumber(forKeyCode: code) { deliver(.moveFocusedWindowToWorkspaceNumber(number)) }
        case .action(let action):
            deliver(action)
        }
    }

    func endWorkspaceCycle() {
        observedWorkspaceCycle = false
        workspaceCycleBinding = nil
        allowsWorkspaceNavigation = false
    }

    func endPresentation(ifGeneration expected: UInt64? = nil) {
        guard expected == nil || expected == generation else { return }
        endWorkspaceCycle()
        observedCommandCycle = false
        commandCycleBinding = nil
        observedUncategorizedCycle = false
        uncategorizedCycleBinding = nil
        isPresenting = false
        capturesTyping = false
    }

    private func deliver(_ action: ShortcutAction) {
        if let actionDelivery { actionDelivery(action); return }
        let generation = generation
        DispatchQueue.main.async { [weak self] in
            self?.onAction?(action, generation)
        }
    }
}

private func globalShortcutCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    return Unmanaged<GlobalShortcutMonitor>.fromOpaque(userInfo).takeUnretainedValue()
        .process(type: type, event: event)
}
