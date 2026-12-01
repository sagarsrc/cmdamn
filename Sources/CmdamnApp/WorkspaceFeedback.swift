import AppKit

/// Brief confirmation that never takes keyboard focus.
@MainActor
final class WorkspaceFeedback {
    private var panel: NSPanel?
    private var inlineContent: NSView?
    private var dismissal: Timer?

    func show(_ title: String, detail: String, in hostWindow: NSWindow? = nil) {
        dismissal?.invalidate()
        panel?.orderOut(nil)
        inlineContent?.removeFromSuperview()
        let content = NativeSurfaceView(fill: .controlBackgroundColor, stroke: NativeTheme.rule, radius: 10)
        let icon = NSImageView(image: NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil)!)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        let message = NSTextField(labelWithString: detail)
        message.font = .systemFont(ofSize: 12, weight: .medium)
        message.lineBreakMode = .byTruncatingMiddle
        message.setAccessibilityLabel(detail)
        message.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(icon)
        content.addSubview(message)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            icon.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            message.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            message.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            message.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        let width = min(360, max(210, message.intrinsicContentSize.width + 50))
        if let host = hostWindow?.contentView {
            content.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(content, positioned: .above, relativeTo: nil)
            NSLayoutConstraint.activate([
                content.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -22),
                content.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -18),
                content.widthAnchor.constraint(equalToConstant: min(width, host.bounds.width - 44)),
                content.heightAnchor.constraint(equalToConstant: 38),
            ])
            inlineContent = content
            dismissal = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak content] _ in
                MainActor.assumeIsolated { content?.removeFromSuperview() }
            }
            return
        }
        // External workspace moves retain the action context in a compact panel.
        message.stringValue = "\(title) · \(detail)"
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 390, height: 44),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = content
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - 195, y: frame.maxY - 84))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        dismissal = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: false) { [weak panel] _ in
            MainActor.assumeIsolated { panel?.orderOut(nil) }
        }
    }
}
