import AppKit

/// Contextual settings for one group; window organization stays in the hub.
@MainActor
final class WorkspaceOptionsController: NSObject {
    private let store: WorkspaceStore
    private var panel: WorkspaceOptionsPanel?
    private var workspaceID: UUID?
    private let content = NSStackView()
    private var ruleButtons: [ObjectIdentifier: String] = [:]

    init(store: WorkspaceStore) { self.store = store }

    func show(workspaceID: UUID, in host: NSWindow) {
        guard panel == nil, host.attachedSheet == nil,
              store.groups.contains(where: { $0.id == workspaceID }) else { return }
        self.workspaceID = workspaceID
        let sheet = WorkspaceOptionsPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 370),
                                          styleMask: [.titled], backing: .buffered, defer: false)
        sheet.title = "Workspace settings"
        sheet.isReleasedWhenClosed = false
        sheet.onDismiss = { [weak self] in self?.dismiss() }
        let root = NativeSurfaceView(fill: NativeTheme.canvas)
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 16
        content.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            content.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24),
        ])
        sheet.contentView = root
        panel = sheet
        render()
        host.beginSheet(sheet)
    }

    private func render() {
        guard let workspaceID, let group = store.groups.first(where: { $0.id == workspaceID }), let panel else { return }
        content.arrangedSubviews.forEach { content.removeArrangedSubview($0); $0.removeFromSuperview() }
        ruleButtons.removeAll()
        let title = label(group.name, size: 20, weight: .semibold)
        content.addArrangedSubview(title)
        content.addArrangedSubview(label("Optional settings for this workspace.", size: 13, secondary: true))
        content.addArrangedSubview(label("Project folder", size: 13, weight: .semibold))
        let project = VSCodeProjectView(store: store, workspaceID: workspaceID)
        content.addArrangedSubview(project)
        project.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        content.addArrangedSubview(label("Automatically include apps", size: 13, weight: .semibold))
        if group.appBundleIDs.isEmpty {
            content.addArrangedSubview(label("No app rules. Add individual windows on the Windows screen.", size: 13, secondary: true))
        } else {
            content.addArrangedSubview(label("New windows from these apps join this workspace.", size: 13, secondary: true))
            for bundleID in group.appBundleIDs.sorted() {
                let name = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundleID }?.localizedName ?? bundleID
                let remove = NSButton(title: "Stop including", target: self, action: #selector(removeRule(_:)))
                NativeTheme.styleButton(remove)
                remove.setAccessibilityLabel("Stop automatically including \(name)")
                ruleButtons[ObjectIdentifier(remove)] = bundleID
                let spacer = NSView()
                spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
                let row = NSStackView(views: [label(name, size: 14), spacer, remove])
                row.distribution = .fill
                row.alignment = .centerY
                content.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            }
        }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let done = NSButton(title: "Done", target: self, action: #selector(closeOptions))
        NativeTheme.styleButton(done)
        done.keyEquivalent = "\r"
        let delete = NSButton(title: "Delete workspace…", target: self, action: #selector(deleteWorkspace))
        NativeTheme.styleButton(delete)
        delete.hasDestructiveAction = true
        let footer = NSStackView(views: [delete, spacer, done])
        footer.distribution = .fill
        content.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        panel.setContentSize(NSSize(width: 620, height: max(330, content.fittingSize.height + 48)))
    }
    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 572).isActive = true
        return label
    }
    @objc private func removeRule(_ sender: NSButton) {
        guard let workspaceID, let bundleID = ruleButtons[ObjectIdentifier(sender)],
              let group = store.groups.first(where: { $0.id == workspaceID }) else { return }
        let windows = WindowProvider.shared.cachedWindows
        _ = store.saveWorkspace(id: workspaceID, name: group.name,
            windows: store.windows(in: workspaceID, from: windows),
            appBundleIDs: group.appBundleIDs.filter { $0 != bundleID },
            preservedMembers: store.unavailableMembers(in: workspaceID, from: windows))
        render()
    }
    @objc private func deleteWorkspace() {
        guard let panel, panel.attachedSheet == nil, let workspaceID,
              let group = store.groups.first(where: { $0.id == workspaceID }) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete \(group.name)?"
        alert.informativeText = "Its windows stay open and become Uncategorized. Saved layouts stay unchanged."
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        let remove = alert.addButton(withTitle: "Delete workspace")
        remove.keyEquivalent = ""
        remove.hasDestructiveAction = true
        alert.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .alertSecondButtonReturn else { return }
            self.store.remove(id: workspaceID)
            self.dismiss()
        }
    }
    @objc private func closeOptions() { dismiss() }
    private func dismiss() {
        guard let panel else { return }
        panel.sheetParent?.endSheet(panel)
        panel.orderOut(nil)
        self.panel = nil
        workspaceID = nil
    }
}

@MainActor
private final class WorkspaceOptionsPanel: NSPanel {
    var onDismiss: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onDismiss?() }
}
