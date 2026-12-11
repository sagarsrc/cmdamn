import AppKit

/// Brief confirmation that never takes keyboard focus.
@MainActor
final class WorkspaceFeedback {
    private var panel: NSPanel?
    private var inlineContent: NSView?
    private var dismissal: Timer?

    func showMove(applicationName: String, workspaceName: String) {
        show("Moved \(applicationName) to", detail: "", workspaceName: workspaceName)
    }

    func show(_ title: String, detail: String, in hostWindow: NSWindow? = nil, workspaceName: String? = nil) {
        dismissal?.invalidate()
        panel?.orderOut(nil)
        inlineContent?.removeFromSuperview()
        let content = NativeSurfaceView(fill: .controlBackgroundColor, stroke: NativeTheme.rule, radius: 10)
        let icon = NSImageView(image: NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil)!)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        let text = workspaceName != nil ? title : (hostWindow == nil ? "\(title) · \(detail)" : detail)
        let message = NSTextField(labelWithString: text)
        message.font = .systemFont(ofSize: 12, weight: .medium)
        message.lineBreakMode = .byTruncatingMiddle
        message.setAccessibilityLabel(text)
        message.toolTip = text
        message.translatesAutoresizingMaskIntoConstraints = false
        let row = NSStackView(views: [message])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        var badgeWidth: CGFloat = 0
        if let workspaceName {
            // The sentence and destination occupy separate columns; spare width
            // belongs to the gutter so short names do not crowd the message.
            let spacer = NSView()
            spacer.setContentHuggingPriority(.init(1), for: .horizontal)
            row.spacing = 0
            row.setCustomSpacing(20, after: message)
            row.addArrangedSubview(spacer)
            let badge = NativeSurfaceView(fill: NativeTheme.selection, stroke: NativeTheme.selectionBorder, radius: 5)
            let label = NSTextField(labelWithString: workspaceName)
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            label.lineBreakMode = .byTruncatingMiddle
            label.toolTip = workspaceName
            label.translatesAutoresizingMaskIntoConstraints = false
            badgeWidth = min(220, label.intrinsicContentSize.width + 20)
            badge.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: badge.leadingAnchor, constant: 10),
                label.trailingAnchor.constraint(equalTo: badge.trailingAnchor, constant: -10),
                label.topAnchor.constraint(equalTo: badge.topAnchor, constant: 6),
                label.bottomAnchor.constraint(equalTo: badge.bottomAnchor, constant: -6),
                badge.widthAnchor.constraint(equalToConstant: badgeWidth),
            ])
            badge.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(badge)
            badgeWidth += 20
        }
        let isMove = workspaceName != nil
        content.addSubview(icon)
        content.addSubview(row)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: isMove ? 16 : 12),
            icon.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            row.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: isMove ? 12 : 8),
            row.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: isMove ? -16 : -14),
            row.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        let width = min(520, max(isMove ? 360 : 210,
                                 message.intrinsicContentSize.width + badgeWidth + (isMove ? 60 : 50)))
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
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: width, height: isMove ? 56 : 44),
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
            panel.setFrameOrigin(NSPoint(x: frame.midX - width / 2, y: frame.maxY - 84))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        dismissal = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: false) { [weak panel] _ in
            MainActor.assumeIsolated { panel?.orderOut(nil) }
        }
    }
}
