import CoreGraphics

enum ShortcutAction: Sendable, Equatable {
    case cycleForward
    case cycleBackward
    case commandReleased
    case openSearch
    case openOverview
    case cancel
    case cycleApp(Bool)
    case cycleWorkspaces(Bool)
    case workspaceModifierReleased
    case cancelWorkspaceCycleIfOutside
    case cycleUncategorized(Bool)
    case uncategorizedModifierReleased
    case moveFocusedWindowToWorkspaceNumber(Int)
    case typeText(String)
    case deleteCharacter
    case move(Int)
    case commit
    case toggleScope
    case manageWorkspaces
    case selectWorkspaceNumber(Int, continueWindowCycle: Bool)
}


/// Each configurable command is defined once here. Settings, validation, defaults
/// and global routing all consume this metadata.
enum ShortcutCommand: String, CaseIterable, Codable, Sendable {
    case cycleWindows, cycleWorkspaces, switchWorkspace, moveWindow, cycleUncategorized, search, overview

    struct Definition: Sendable {
        let title: String
        let help: String
        let defaultBinding: ShortcutBinding
        let behavior: Behavior
    }

    enum Behavior: Sendable {
        case windowCycle
        case workspaceCycle
        case uncategorizedCycle
        case selectWorkspaceNumber
        case moveWindowToWorkspaceNumber
        case action(ShortcutAction)

        var isNumberFamily: Bool {
            switch self {
            case .selectWorkspaceNumber, .moveWindowToWorkspaceNumber: true
            default: false
            }
        }
        var isCycle: Bool {
            switch self {
            case .windowCycle, .workspaceCycle, .uncategorizedCycle: true
            default: false
            }
        }
    }

    var definition: Definition {
        switch self {
        case .cycleWindows:
            Definition(title: "Windows and workspaces",
                help: "Tab cycles windows; Left/Right changes workspace; type to search; release to open.",
                defaultBinding: ShortcutBinding(keyCode: 48, modifiers: CGEventFlags.maskCommand.rawValue),
                behavior: .windowCycle)
        case .cycleWorkspaces:
            Definition(title: "Cycle workspaces",
                help: "Optional. Command-Tab already includes workspace navigation.",
                defaultBinding: ShortcutBinding(keyCode: 48, modifiers: CGEventFlags.maskAlternate.rawValue, enabled: false),
                behavior: .workspaceCycle)
        case .switchWorkspace:
            Definition(title: "Switch workspace",
                help: "1–9 selects a workspace; 0 selects Uncategorized.",
                defaultBinding: ShortcutBinding(keyCode: 18, modifiers: CGEventFlags.maskCommand.rawValue, rightCommand: true),
                behavior: .selectWorkspaceNumber)
        case .moveWindow:
            Definition(title: "Move focused window",
                help: "Double-tap Right Cmd, release, then press 1–9 or 0. Or record a modifier shortcut.",
                defaultBinding: ShortcutBinding(keyCode: 18, modifiers: 0, gesture: .doubleTapRightCommand),
                behavior: .moveWindowToWorkspaceNumber)
        case .cycleUncategorized:
            Definition(title: "Cycle Uncategorized windows",
                help: "Optional. Hold to cycle; Shift reverses.",
                defaultBinding: ShortcutBinding(keyCode: 48, modifiers: CGEventFlags.maskAlternate.rawValue, enabled: false),
                behavior: .uncategorizedCycle)
        case .search:
            Definition(title: "Standalone search",
                help: "Optional. Command-Tab already supports typing.",
                defaultBinding: ShortcutBinding(keyCode: 49, modifiers: CGEventFlags.maskAlternate.rawValue, enabled: false),
                behavior: .action(.openSearch))
        case .overview:
            Definition(title: "Workspace overview",
                help: "Organize windows by workspace.",
                defaultBinding: ShortcutBinding(keyCode: 49, modifiers: CGEventFlags.maskAlternate.rawValue),
                behavior: .action(.openOverview))
        }
    }

    var title: String { definition.title }
    var help: String { definition.help }
    var defaultBinding: ShortcutBinding { definition.defaultBinding }
    var isNumberFamily: Bool { definition.behavior.isNumberFamily }
    var isCycle: Bool { definition.behavior.isCycle }
}
