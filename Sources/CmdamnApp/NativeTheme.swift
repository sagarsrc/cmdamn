import AppKit

/// System colors keep utility surfaces consistent with the user's Mac.
@MainActor
enum NativeTheme {
    enum Appearance: String, CaseIterable, Codable {
        case system, light, dark
        var title: String { switch self { case .system: "System"; case .light: "Light"; case .dark: "Dark" } }
        var native: NSAppearance? {
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }
    static let appearanceKey = "appearance.mode.v1"
    static func preference(in defaults: UserDefaults = .standard) -> Appearance {
        defaults.string(forKey: appearanceKey).flatMap(Appearance.init(rawValue:)) ?? .system
    }
    static func applyAppearance() { NSApp.appearance = preference().native }
    static func setAppearance(_ appearance: Appearance) {
        UserDefaults.standard.set(appearance.rawValue, forKey: appearanceKey)
        applyAppearance()
    }

    static let canvas = NSColor.windowBackgroundColor
    static let sidebar = NSColor.underPageBackgroundColor
    static let surface = NSColor.controlBackgroundColor
    static let rule = NSColor.separatorColor
    static let accent = NSColor.controlAccentColor
    static var selection: NSColor { NSColor.labelColor.withAlphaComponent(0.09) }
    static var hover: NSColor { NSColor.labelColor.withAlphaComponent(0.04) }
    static var selectionBorder: NSColor { NSColor.labelColor.withAlphaComponent(0.28) }
    static let windowRadius: CGFloat = 16

    static func applyWindowSurface(window: NSWindow? = nil, content: NSView) {
        let nativeChrome = window?.styleMask.contains(.titled) == true
        content.wantsLayer = true
        content.layer?.cornerRadius = nativeChrome ? 0 : windowRadius
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        if let window, !nativeChrome {
            window.isOpaque = false
            window.backgroundColor = .clear
        }
    }

    static func styleButton(_ button: NSButton) {
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.font = .systemFont(ofSize: 13, weight: .regular)
        button.imageScaling = .scaleProportionallyDown
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    static func font(ofSize size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        .systemFont(ofSize: size, weight: weight)
    }
}

/// Layer colors must be resolved again when the effective system appearance changes.
@MainActor
final class NativeSurfaceView: NSView {
    var acceptsKeyboardFocus = false
    override var acceptsFirstResponder: Bool { acceptsKeyboardFocus }
    var fill: NSColor { didSet { needsDisplay = true } }
    var stroke: NSColor { didSet { needsDisplay = true } }

    init(fill: NSColor, stroke: NSColor = .clear, radius: CGFloat = 0) {
        self.fill = fill
        self.stroke = stroke
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
    }
    required init?(coder: NSCoder) { nil }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = fill.cgColor
            layer?.borderColor = stroke.cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
class NativeSurfaceStackView: NSStackView {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NativeTheme.surface.cgColor
            layer?.borderColor = NativeTheme.rule.cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
