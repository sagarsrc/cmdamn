import AppKit

private final class SetupDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// One deliberate setup journey. Neither opening this window nor checking its
/// status requests permission; system prompts are tied to labeled buttons.
@MainActor
final class OnboardingController: NSObject {
    static let completionKey = "onboarding.completed.v1"
    static var isCompleted: Bool { UserDefaults.standard.bool(forKey: completionKey) }

    var onFinish: (() -> Void)?
    var onCheckAccess: (() -> Bool)?
    var onOpenWorkspace: (() -> Void)?

    private var window: NSWindow?
    private let root = NSStackView()
    private let scrollView = NSScrollView()
    private var step = 0
    private var statusOnly = false
    private var status = PermissionStatus.snapshot()

    func show() {
        statusOnly = false
        step = 0
        present()
    }

    func showPermissionStatus() {
        statusOnly = true
        step = 1
        present()
    }

    func refreshIfVisible() {
        guard window?.isVisible == true, step == 1 else { return }
        checkStatus()
        render()
    }

    private func present() {
        if window == nil { buildWindow() }
        checkStatus()
        render()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func buildWindow() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 620),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Welcome to Cmdamn"
        window.isReleasedWhenClosed = false
        window.backgroundColor = NativeTheme.canvas
        let scroll = scrollView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let document = SetupDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        window.contentView?.addSubview(scroll)
        if let content = window.contentView { NativeTheme.applyWindowSurface(window: window, content: content) }
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 20
        root.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(root)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            root.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 36),
            root.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -36),
            root.topAnchor.constraint(equalTo: document.topAnchor, constant: 30),
            root.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -26),
        ])
        window.center()
        self.window = window
    }

    private func checkStatus() {
        let ready = onCheckAccess?() ?? false
        status = PermissionStatus.snapshot(shortcutsReady: ready)
    }

    private func render() {
        for view in root.arrangedSubviews { root.removeArrangedSubview(view); view.removeFromSuperview() }
        window?.title = statusOnly ? "Window access & shortcuts" : "Welcome to Cmdamn"
        let eyebrow = label(statusOnly ? "CMDAMN · STATUS" : "CMDAMN · LET’S GET YOU SET UP", size: 11, weight: .bold)
        eyebrow.textColor = .secondaryLabelColor
        root.addArrangedSubview(eyebrow)
        if !statusOnly {
            let progress = NSStackView()
            progress.orientation = .horizontal
            progress.spacing = 22
            for (index, name) in ["1  Your windows", "2  Enable switching", "3  Ready"].enumerated() {
                let item = label(name, size: 12, weight: index == step ? .semibold : .regular)
                item.textColor = index == step ? NativeTheme.accent : .tertiaryLabelColor
                progress.addArrangedSubview(item)
            }
            root.addArrangedSubview(progress)
        }
        switch step {
        case 0: renderWelcome()
        case 1: renderPermissions()
        default: renderReady()
        }
        root.layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func renderWelcome() {
        let logo = NSImageView(image: CmdamnBrand.image)
        logo.imageScaling = .scaleProportionallyDown
        logo.setAccessibilityLabel("Cmdamn logo")
        logo.widthAnchor.constraint(equalToConstant: 64).isActive = true
        logo.heightAnchor.constraint(equalToConstant: 64).isActive = true
        root.addArrangedSubview(logo)
        root.addArrangedSubview(label("The right windows.\nOne place to switch.", size: 32, weight: .semibold))
        root.addArrangedSubview(body("Put one Safari window and your project’s terminal in Work. Keep another Safari window in Personal. A workspace holds the individual windows you choose, even when they belong to the same app."))
        root.addArrangedSubview(card(title: "Choose windows, not entire apps", detail: "Select individual windows by title. Including future windows of an app is an optional choice."))
        root.addArrangedSubview(card(title: "Your windows, grouped your way", detail: "Groups are independent of macOS desktops. Windows keep their positions across connected displays."))
        root.addArrangedSubview(buttons([
            button("Set up later", action: #selector(closeWindow)),
            button("Set up switching", action: #selector(nextStep), primary: true),
        ]))
    }

    private func renderPermissions() {
        root.addArrangedSubview(label(statusOnly ? "Window access & shortcuts" : "Enable window switching.", size: 28, weight: .semibold))
        root.addArrangedSubview(body("Cmdamn needs Accessibility access to read window titles and focus the window you choose. Permission requests happen here, when you choose them."))
        root.addArrangedSubview(permissionRow("Window access", detail: status.accessibility ? "Accessibility is enabled." : "Required to find and activate individual windows.", enabled: status.accessibility))
        root.addArrangedSubview(permissionRow("Keyboard switching", detail: status.shortcutsReady ? "Command-Tab is ready to use." : "Not active yet. Enable window access, then check again.", enabled: status.shortcutsReady))
        if !status.accessibility {
            root.addArrangedSubview(button("Enable window access…", action: #selector(requestAccessibility), primary: true))
        } else if !status.shortcutsReady && !status.inputMonitoring {
            root.addArrangedSubview(button("Enable keyboard access…", action: #selector(requestKeyboard)))
        }
        let note = body("After changing access in System Settings, return here and choose Check again. Cmdamn will reconnect its shortcuts silently.")
        note.textColor = .secondaryLabelColor
        root.addArrangedSubview(note)
        var actions = [button("Check again", action: #selector(recheck))]
        if statusOnly { actions.append(button("Done", action: #selector(closeWindow), primary: true)) }
        else {
            actions.insert(button("Back", action: #selector(previousStep)), at: 0)
            let next = button("Continue", action: #selector(nextStep), primary: true)
            next.isEnabled = status.isReady
            actions.append(next)
        }
        root.addArrangedSubview(buttons(actions))
    }

    private func renderReady() {
        root.addArrangedSubview(label("Ready when you are.", size: 32, weight: .semibold))
        root.addArrangedSubview(body("Create your first workspace by choosing the individual windows that belong together. Nothing is assigned automatically."))
        let preferences = ShortcutPreferences.shared
        root.addArrangedSubview(card(title: "\(preferences.binding(.cycleWindows).title)    Workspace windows", detail: "Hold the shortcut modifiers to cycle. Start typing to search; release to switch."))
        root.addArrangedSubview(card(title: "\(preferences.binding(.switchWorkspace).title)    Switch workspace", detail: "The same modifiers work with 1–9, or 0 for Uncategorized. Move a focused window with \(preferences.binding(.moveWindow).title), using its workspace number."))
        root.addArrangedSubview(card(title: "\(preferences.binding(.cycleUncategorized).title)    Uncategorized windows", detail: "Cycle windows you haven’t assigned yet. Record your preferred keys in the Shortcuts sidebar tab."))
        root.addArrangedSubview(card(title: "⌘ `    This app’s windows", detail: "Type during Command-Tab to search. Matching windows from other workspaces appear below your workspace results."))
        root.addArrangedSubview(buttons([
            button("Back", action: #selector(previousStep)),
            button("Finish & create a workspace", action: #selector(finish), primary: true),
        ]))
    }

    private func permissionRow(_ title: String, detail: String, enabled: Bool) -> NSView {
        let indicator = NSImageView(image: NSImage(systemSymbolName: enabled ? "checkmark.circle.fill" : "circle", accessibilityDescription: enabled ? "Ready" : "Not ready")!)
        indicator.contentTintColor = enabled ? NativeTheme.accent : .secondaryLabelColor
        indicator.widthAnchor.constraint(equalToConstant: 22).isActive = true
        let text = NSStackView(views: [label(title, size: 14, weight: .semibold), body(detail, size: 12)])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 4
        let row = NSStackView(views: [indicator, text])
        row.spacing = 12
        row.alignment = .centerY
        return row
    }

    private func card(title: String, detail: String) -> NSView {
        let stack = NSStackView(views: [label(title, size: 14, weight: .semibold), body(detail, size: 12)])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        stack.wantsLayer = true
        stack.layer?.backgroundColor = NativeTheme.hover.cgColor
        stack.layer?.cornerRadius = 10
        stack.widthAnchor.constraint(equalToConstant: 648).isActive = true
        return stack
    }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.maximumNumberOfLines = 0
        return field
    }

    private func body(_ text: String, size: CGFloat = 14) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: size)
        field.textColor = .secondaryLabelColor
        field.preferredMaxLayoutWidth = 610
        field.widthAnchor.constraint(lessThanOrEqualToConstant: 648).isActive = true
        return field
    }

    private func button(_ title: String, action: Selector, primary: Bool = false) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        NativeTheme.styleButton(button)
        if primary { button.keyEquivalent = "\r" }
        return button
    }

    private func buttons(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 12
        return stack
    }

    @objc private func nextStep() {
        checkStatus()
        if step == 1 && !status.isReady { render(); return }
        step = min(2, step + 1)
        render()
    }
    @objc private func previousStep() { step = max(0, step - 1); render() }
    @objc private func recheck() { checkStatus(); render() }
    @objc private func requestAccessibility() { AccessibilityPermission.requestIfNeeded(); checkStatus(); render() }
    @objc private func requestKeyboard() { CGRequestListenEventAccess(); checkStatus(); render() }
    @objc private func closeWindow() { window?.orderOut(nil) }
    @objc private func finish() {
        checkStatus()
        guard status.isReady else { step = 1; render(); return }
        UserDefaults.standard.set(true, forKey: Self.completionKey)
        window?.orderOut(nil)
        onFinish?()
        onOpenWorkspace?()
    }
}
