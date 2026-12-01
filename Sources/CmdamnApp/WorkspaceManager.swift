import AppKit

private final class SettingsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// Settings can share the main hub's panel or open in a standalone window.
@MainActor
final class WorkspaceManager: NSObject {
    enum Section: CaseIterable { case shortcuts, savedLayouts, general
        var title: String {
            switch self { case .shortcuts: "Shortcuts"; case .savedLayouts: "Saved layouts"; case .general: "General" }
        }
        var symbol: String {
            switch self { case .shortcuts: "keyboard"; case .savedLayouts: "square.stack"; case .general: "gearshape" }
        }
    }
    var onOpenPermissions: (() -> Void)?
    var onImportPreferences: ((NSWindow) -> Void)?
    var onExportPreferences: ((NSWindow) -> Void)?
    private let preferencesResult = NSTextField(wrappingLabelWithString: "")
    private var preferencesResultMessage = ""
    private let followFocusKey = "followFocusedWindowWorkspace"
    var onHoverSelectionChanged: ((Bool) -> Void)?
    var hoverSelectionEnabled = true
    private let store: WorkspaceStore
    private var window: NSWindow?
    private var rootView: NSView?
    private var section: Section = .shortcuts
    private var onBack: (() -> Void)?
    private var isSaving = false
    private var savePrompt: SavedLayoutNamePrompt?
    private let saveFeedback = NSTextField(labelWithString: "")
    private let saveConfirmation = WorkspaceFeedback()
    private let quickSaveKey = "workspaceLayout.quickSaveID.v1"
    private let navigation = WorkspaceNavigationView()
    private let settingsHeader = NSStackView()
    private let detail = NSStackView()
    private var layoutsView: SavedLayoutsView?

    init(store: WorkspaceStore) {
        self.store = store
        super.init()
        store.onChange = { [weak self] in
            guard let self, self.rootView?.window?.isVisible == true, !self.isSaving else { return }
            if self.section == .savedLayouts { self.layoutsView?.refresh() }
        }
    }

    func makeSettingsView(section: Section = .shortcuts, onBack: (() -> Void)? = nil) -> NSView {
        store.reload()
        self.section = section
        self.onBack = onBack
        if rootView == nil { buildContent() }
        NativeTheme.applyWindowSurface(content: rootView!)
        window?.orderOut(nil)
        renderSidebar()
        renderDetail()
        return rootView!
    }

    func show(section: Section = .shortcuts) {
        let content = makeSettingsView(section: section)
        if window == nil {
            let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            settings.title = "Cmdamn Settings"
            settings.minSize = NSSize(width: 960, height: 640)
            settings.isReleasedWhenClosed = false
            settings.backgroundColor = NativeTheme.canvas
            settings.center()
            window = settings
        }
        window?.contentView = content
        NativeTheme.applyWindowSurface(window: window, content: content)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func buildContent() {
        let root = NativeSurfaceView(fill: NativeTheme.canvas)
        NativeTheme.applyWindowSurface(content: root)
        settingsHeader.orientation = .horizontal
        settingsHeader.alignment = .centerY
        settingsHeader.spacing = 12
        settingsHeader.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(settingsHeader)
        navigation.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(navigation)
        navigation.onSelect = { [weak self] destination in
            guard let self else { return }
            if let section = destination.section {
                self.section = section
                self.renderSidebar()
                self.renderDetail()
            } else { self.onBack?() }
        }
        detail.orientation = .vertical
        detail.alignment = .leading
        detail.spacing = 16
        detail.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(detail)
        let width = detail.widthAnchor.constraint(equalToConstant: 820)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            settingsHeader.leadingAnchor.constraint(equalTo: navigation.trailingAnchor, constant: 28),
            settingsHeader.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            settingsHeader.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            settingsHeader.heightAnchor.constraint(equalToConstant: 32),
            navigation.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            navigation.topAnchor.constraint(equalTo: root.topAnchor),
            navigation.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            navigation.widthAnchor.constraint(equalToConstant: WorkspaceNavigationView.width),
            width,
            detail.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -WorkspaceNavigationView.width - 56),
            detail.centerXAnchor.constraint(equalTo: root.centerXAnchor, constant: WorkspaceNavigationView.width / 2),
            detail.topAnchor.constraint(equalTo: settingsHeader.bottomAnchor, constant: 20),
            detail.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24),
        ])
        rootView = root
    }

    private func renderSidebar() {
        navigation.selected = .settings(section)
        clear(settingsHeader)
        let title = label(section.title, size: 22, weight: .semibold)
        settingsHeader.addArrangedSubview(title)
        settingsHeader.addArrangedSubview(flexibleSpace())
        let done = button("Done", action: #selector(closeSettings))
        done.controlSize = .large
        settingsHeader.addArrangedSubview(done)
    }

    @objc private func closeSettings() {
        if let onBack { onBack() } else { window?.close() }
    }

    private func renderDetail() {
        clear(detail)
        layoutsView = nil
        switch section {
        case .shortcuts:
            let shortcuts = ShortcutSettingsView()
            addFlexible(scroll(document: shortcuts))
        case .savedLayouts:
            let layouts = SavedLayoutsView(store: store)
            layoutsView = layouts
            layouts.onChange = { [weak self] in self?.renderSidebar() }
            addFlexible(layouts)
        case .general: renderGeneral()
        }
    }

    func showPreferencesResult(_ message: String) {
        preferencesResultMessage = message
        preferencesResult.stringValue = message
        preferencesResult.isHidden = message.isEmpty
        if section == .general, rootView?.window?.isVisible == true { renderDetail() }
    }

    private func renderGeneral() {
        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 22

        let modes = NativeTheme.Appearance.allCases
        let appearance = NSSegmentedControl(labels: modes.map(\.title), trackingMode: .selectOne,
                                            target: self, action: #selector(changeAppearance(_:)))
        appearance.segmentStyle = .rounded
        appearance.selectedSegment = modes.firstIndex(of: NativeTheme.preference()) ?? 0
        appearance.setAccessibilityLabel("Appearance")
        appearance.font = .systemFont(ofSize: 13)
        for index in modes.indices { appearance.setWidth(76, forSegment: index) }
        addSettingsGroup("Appearance", to: content, rows: [settingsRow("Theme", help: "System follows your Mac’s light or dark appearance.", control: appearance)])

        let follow = NSSwitch()
        follow.target = self
        follow.action = #selector(changeFollowFocus(_:))
        follow.state = (UserDefaults.standard.object(forKey: followFocusKey) as? Bool ?? true) ? .on : .off
        follow.setAccessibilityLabel("Follow focused window workspace")
        let hover = NSSwitch()
        hover.target = self
        hover.action = #selector(changeHoverSwitch(_:))
        hover.state = hoverSelectionEnabled ? .on : .off
        hover.setAccessibilityLabel("Select windows on hover")
        addSettingsGroup("Window switching", to: content, rows: [
            settingsRow("Follow the focused window", help: "Switch workspace scope when you focus one of its windows.", control: follow),
            settingsRow("Select windows on hover", help: "Point to a window in the switcher to select it.", control: hover),
        ])
        let importButton = button("Import…", action: #selector(importPreferences))
        importButton.isEnabled = onImportPreferences != nil
        let exportButton = button("Export…", action: #selector(exportPreferences))
        exportButton.isEnabled = onExportPreferences != nil
        let actions = NSStackView(views: [importButton, exportButton])
        actions.spacing = 8
        addSettingsGroup("Configuration", to: content, rows: [settingsRow("Import or export settings", help: "Workspaces, layouts, shortcuts and appearance in one JSON file.", control: actions)])
        preferencesResult.font = .systemFont(ofSize: 13)
        preferencesResult.textColor = .secondaryLabelColor
        preferencesResult.stringValue = preferencesResultMessage
        preferencesResult.isHidden = preferencesResultMessage.isEmpty
        content.addArrangedSubview(preferencesResult)
        preferencesResult.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        let reset = button("Reset all workspaces…", action: #selector(resetAllWorkspaces))
        reset.isEnabled = !store.groups.isEmpty
        let recovery = NSStackView(views: [reset])
        recovery.spacing = 8
        if store.groups.isEmpty && store.canRestoreLastReset {
            recovery.addArrangedSubview(button("Restore last reset", action: #selector(restoreLastReset)))
        }
        addSettingsGroup("Workspace recovery", to: content, rows: [settingsRow("Reset workspace organization", help: "Remove groups and assignments. Open windows and saved layouts stay intact.", control: recovery)])
        addFlexible(scroll(document: content))
        detail.addArrangedSubview(button("Permissions…", action: #selector(openPermissions)))
    }

    private func settingsRow(_ title: String, help: String, control: NSView) -> NSView {
        let name = label(title, size: 14, weight: .medium)
        let description = NSTextField(wrappingLabelWithString: help)
        description.font = .systemFont(ofSize: 13)
        description.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [name, description])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 4
        labels.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSView()
        let controlWidth = control.fittingSize.width
        if controlWidth > 0 { control.widthAnchor.constraint(equalToConstant: controlWidth).isActive = true }
        labels.translatesAutoresizingMaskIntoConstraints = false
        control.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(labels)
        row.addSubview(control)
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 76),
            labels.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 18),
            labels.trailingAnchor.constraint(equalTo: control.leadingAnchor, constant: -24),
            labels.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            labels.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor, constant: 16),
            labels.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor, constant: -16),
            description.widthAnchor.constraint(equalTo: labels.widthAnchor),
            control.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -18),
            control.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        return row
    }

    private func addSettingsGroup(_ title: String, to container: NSStackView, rows: [NSView]) {
        container.addArrangedSubview(label(title, size: 13, weight: .semibold))
        if let heading = container.arrangedSubviews.last { container.setCustomSpacing(8, after: heading) }
        let group = NativeSurfaceView(fill: NativeTheme.surface, stroke: NativeTheme.rule, radius: 10)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        group.addSubview(stack)
        for (index, row) in rows.enumerated() {
            if index > 0 {
                let separator = NSBox()
                separator.boxType = .separator
                stack.addArrangedSubview(separator)
                separator.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36).isActive = true
            }
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        container.addArrangedSubview(group)
        NSLayoutConstraint.activate([
            group.widthAnchor.constraint(equalTo: container.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: group.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: group.trailingAnchor),
            stack.topAnchor.constraint(equalTo: group.topAnchor),
            stack.bottomAnchor.constraint(equalTo: group.bottomAnchor),
        ])
    }

    @objc private func changeAppearance(_ sender: NSSegmentedControl) {
        let modes = NativeTheme.Appearance.allCases
        guard modes.indices.contains(sender.selectedSegment) else { return }
        NativeTheme.setAppearance(modes[sender.selectedSegment])
    }
    @objc private func changeHoverSwitch(_ sender: NSSwitch) {
        hoverSelectionEnabled = sender.state == .on
        onHoverSelectionChanged?(hoverSelectionEnabled)
    }

    @objc private func changeFollowFocus(_ sender: NSSwitch) {
        UserDefaults.standard.set(sender.state == .on, forKey: followFocusKey)
    }
    @objc private func importPreferences() {
        guard let host = rootView?.window else { return }
        onImportPreferences?(host)
    }
    @objc private func exportPreferences() {
        guard let host = rootView?.window else { return }
        onExportPreferences?(host)
    }

    func saveCurrentLayout(in window: NSWindow, completion: ((String) -> Void)? = nil) {
        guard savePrompt == nil, window.attachedSheet == nil else { return }
        func report(_ message: String) {
            saveFeedback.stringValue = message
            saveConfirmation.show("Layout saved", detail: message, in: window)
            completion?(message)
        }
        if let raw = UserDefaults.standard.string(forKey: quickSaveKey), let id = UUID(uuidString: raw),
           let layout = store.savedLayouts.first(where: { $0.id == id }), store.updateLayout(id: id) {
            report("Saved “\(layout.name)”.")
            return
        }
        let prompt = SavedLayoutNamePrompt(existingNames: store.savedLayouts.map(\.name))
        savePrompt = prompt
        prompt.present(in: window) { [weak self] name in
            guard let self else { return }
            self.savePrompt = nil
            guard let name, let id = self.store.saveLayout(name: name) else { return }
            UserDefaults.standard.set(id.uuidString, forKey: self.quickSaveKey)
            let message = "Saved “\(name)”."
            self.saveFeedback.stringValue = message
            self.saveConfirmation.show("Layout saved", detail: message, in: window)
            completion?(message)
        }
    }

    private func addFlexible(_ child: NSView) {
        child.setContentHuggingPriority(.defaultLow, for: .vertical)
        detail.addArrangedSubview(child)
        child.widthAnchor.constraint(equalTo: detail.widthAnchor).isActive = true
        child.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
    }

    @objc private func backToWindows() { onBack?() }
    @objc private func openPermissions() { onOpenPermissions?() }
    @objc private func changeHover(_ sender: NSButton) {
        hoverSelectionEnabled = sender.state == .on
        UserDefaults.standard.set(hoverSelectionEnabled, forKey: SwitcherPreferences.hoverSelectionKey)
        onHoverSelectionChanged?(hoverSelectionEnabled)
    }
    @objc private func resetAllWorkspaces() {
        guard !store.groups.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Reset all workspaces?"
        alert.informativeText = "This removes all named workspaces, window assignments, and automatic app rules. Your windows stay open. Shortcuts and saved layouts stay unchanged. You can restore this reset while no new workspaces have been created."
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        let reset = alert.addButton(withTitle: "Reset all workspaces")
        reset.keyEquivalent = ""
        reset.hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        isSaving = true
        _ = store.resetAllWorkspaces()
        isSaving = false
        renderDetail()
    }
    @objc private func restoreLastReset() {
        guard store.groups.isEmpty, store.canRestoreLastReset else { return }
        isSaving = true
        let restored = store.restoreLastReset()
        isSaving = false
        if restored { renderDetail() }
    }

    private func scroll(document: NSStackView) -> NSScrollView {
        document.translatesAutoresizingMaskIntoConstraints = false
        let container = SettingsDocumentView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(document)
        let result = NSScrollView()
        result.translatesAutoresizingMaskIntoConstraints = false
        result.hasVerticalScroller = true
        result.autohidesScrollers = true
        result.drawsBackground = false
        result.documentView = container
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalTo: result.contentView.widthAnchor),
            document.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            document.topAnchor.constraint(equalTo: container.topAnchor),
            document.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return result
    }
    private func label(_ value: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
        let label = NSTextField(labelWithString: value)
        label.font = NativeTheme.font(ofSize: size, weight: weight)
        return label
    }
    private func button(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        NativeTheme.styleButton(button)
        return button
    }
    private func flexibleSpace() -> NSView { let space = NSView(); space.setContentHuggingPriority(.defaultLow, for: .horizontal); return space }
    private func clear(_ stack: NSStackView) { stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() } }
}
