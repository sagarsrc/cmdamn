import AppKit

private final class SavedLayoutsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// A self-contained page for named, local snapshots of workspace organization.
/// The containing manager supplies the page title and refreshes its sidebar via
/// onChange. Layout actions never open/close windows or change keyboard shortcuts.
@MainActor
final class SavedLayoutsView: NSView {
    var onChange: (() -> Void)?
    private let store: WorkspaceStore
    private let rows = NSStackView()
    private let feedback = NSTextField(wrappingLabelWithString: "")
    private var namePrompt: SavedLayoutNamePrompt?
    private var isPresentingConfirmation = false

    init(store: WorkspaceStore) {
        self.store = store
        super.init(frame: .zero)
        let description = NSTextField(wrappingLabelWithString: "Save a named copy of your workspace names, order, and window assignments. Restore it whenever you need that setup again.")
        description.font = NativeTheme.font(ofSize: 12)
        description.textColor = .secondaryLabelColor
        let save = NSButton(title: "Save current layout…", target: self, action: #selector(saveCurrentLayout))
        NativeTheme.styleButton(save)
        save.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)
        save.imagePosition = .imageLeading
        let toolbar = NSStackView(views: [description, save])
        toolbar.orientation = .horizontal
        toolbar.alignment = .centerY
        toolbar.spacing = 20
        description.setContentHuggingPriority(.defaultLow, for: .horizontal)
        save.setContentHuggingPriority(.required, for: .horizontal)
        save.setContentCompressionResistancePriority(.required, for: .horizontal)
        feedback.font = NativeTheme.font(ofSize: 12)
        feedback.textColor = .secondaryLabelColor
        feedback.setAccessibilityRole(.staticText)

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let document = SavedLayoutsDocumentView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 12
        rows.translatesAutoresizingMaskIntoConstraints = false
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rows)
        scroll.documentView = document
        [toolbar, feedback, scroll].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: trailingAnchor),
            toolbar.topAnchor.constraint(equalTo: topAnchor),
            feedback.leadingAnchor.constraint(equalTo: leadingAnchor),
            feedback.trailingAnchor.constraint(equalTo: trailingAnchor),
            feedback.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 12),
            feedback.heightAnchor.constraint(greaterThanOrEqualToConstant: 18),
            scroll.topAnchor.constraint(equalTo: feedback.bottomAnchor, constant: 14),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            rows.topAnchor.constraint(equalTo: document.topAnchor),
            rows.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -12),
        ])
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    func refresh() {
        rows.arrangedSubviews.forEach { rows.removeArrangedSubview($0); $0.removeFromSuperview() }
        if store.savedLayouts.isEmpty {
            let title = NSTextField(labelWithString: "No saved layouts yet")
            title.font = NativeTheme.font(ofSize: 17, weight: .semibold)
            let detail = NSTextField(wrappingLabelWithString: "Save your current setup before making changes or resetting workspace assignments. Your named layouts remain available after a reset.")
            detail.font = NativeTheme.font(ofSize: 12)
            detail.textColor = .secondaryLabelColor
            let empty = NativeSurfaceStackView(views: [title, detail])
            empty.orientation = .vertical
            empty.alignment = .leading
            empty.spacing = 8
            empty.edgeInsets = NSEdgeInsets(top: 24, left: 20, bottom: 24, right: 20)
            empty.wantsLayer = true
            empty.layer?.cornerRadius = 10
            empty.layer?.backgroundColor = NativeTheme.surface.cgColor
            rows.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            detail.widthAnchor.constraint(equalTo: empty.widthAnchor, constant: -40).isActive = true
            return
        }
        for layout in store.savedLayouts { addRow(layout) }
    }

    private func addRow(_ layout: SavedWorkspaceLayout) {
        let title = NSTextField(labelWithString: layout.name)
        title.font = NativeTheme.font(ofSize: 14, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.toolTip = layout.name
        let count = "\(layout.workspaceCount) workspace\(layout.workspaceCount == 1 ? "" : "s")"
        let details = NSTextField(labelWithString: "\(count)  ·  Saved \(layout.savedAt.formatted(date: .abbreviated, time: .shortened))")
        details.font = NativeTheme.font(ofSize: 11)
        details.textColor = .secondaryLabelColor
        details.lineBreakMode = .byTruncatingTail
        let labels = NSStackView(views: [title, details])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 5
        labels.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let restore = actionButton("Restore…", id: layout.id, action: #selector(restoreLayout(_:)))
        let delete = actionButton("Delete…", id: layout.id, action: #selector(deleteLayout(_:)))
        delete.hasDestructiveAction = true
        let row = NativeSurfaceStackView(views: [labels, restore, delete])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        row.wantsLayer = true
        row.layer?.backgroundColor = NativeTheme.surface.cgColor
        row.layer?.cornerRadius = 10
        row.layer?.borderWidth = 1
        row.layer?.borderColor = NativeTheme.rule.cgColor
        rows.addArrangedSubview(row)
        NSLayoutConstraint.activate([
            row.widthAnchor.constraint(equalTo: rows.widthAnchor),
            labels.widthAnchor.constraint(equalTo: row.widthAnchor, constant: -244),
            title.widthAnchor.constraint(equalTo: labels.widthAnchor),
            details.widthAnchor.constraint(equalTo: labels.widthAnchor),
            restore.widthAnchor.constraint(equalToConstant: 92),
            delete.widthAnchor.constraint(equalToConstant: 92),
        ])
        restore.setAccessibilityLabel("Restore layout \(layout.name)")
        delete.setAccessibilityLabel("Delete saved layout \(layout.name)")
    }

    private func actionButton(_ title: String, id: UUID, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        NativeTheme.styleButton(button)
        button.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
        button.setContentHuggingPriority(.required, for: .horizontal)
        return button
    }

    @objc private func saveCurrentLayout() {
        guard namePrompt == nil, !isPresentingConfirmation, let window else { return }
        let prompt = SavedLayoutNamePrompt(existingNames: store.savedLayouts.map(\.name))
        namePrompt = prompt
        prompt.present(in: window) { [weak self] name in
            guard let self else { return }
            self.namePrompt = nil
            guard let name else { return }
            guard self.store.saveLayout(name: name) != nil else {
                self.feedback.textColor = .systemRed
                self.feedback.stringValue = "Could not save this layout. Use a unique name and try again."
                return
            }
            self.didChange("Saved “\(name)”.")
        }
    }

    @objc private func restoreLayout(_ button: NSButton) {
        guard let id = UUID(uuidString: button.identifier?.rawValue ?? ""),
              let layout = store.savedLayouts.first(where: { $0.id == id }) else { return }
        confirm(title: "Restore “\(layout.name)”?",
            message: "This replaces your current workspace names, order, and assignments with the saved layout. Open windows stay open. Keyboard shortcuts stay unchanged. Save your current layout first if you want to keep it.",
            action: "Restore layout") { [weak self] in
            guard let self else { return }
            if self.store.restoreLayout(id: id, windows: WindowProvider.shared.currentWindows()) { self.didChange("Restored “\(layout.name)”.") }
            else { self.showFailure("This saved layout is no longer available.") }
        }
    }

    @objc private func deleteLayout(_ button: NSButton) {
        guard let id = UUID(uuidString: button.identifier?.rawValue ?? ""),
              let layout = store.savedLayouts.first(where: { $0.id == id }) else { return }
        confirm(title: "Delete “\(layout.name)”?",
            message: "This removes the saved copy. Your current workspaces and open windows stay unchanged.",
            action: "Delete saved layout") { [weak self] in
            guard let self else { return }
            if self.store.removeSavedLayout(id: id) { self.didChange("Deleted saved layout “\(layout.name)”.") }
            else { self.showFailure("This saved layout is no longer available.") }
        }
    }

    private func confirm(title: String, message: String, action: String, completion: @escaping () -> Void) {
        guard namePrompt == nil, !isPresentingConfirmation, let window else { return }
        isPresentingConfirmation = true
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        // The safe action owns Return. The destructive action requires an
        // explicit click, preventing an accidental restore/delete on Enter.
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: action)
        alert.buttons[0].keyEquivalent = "\r"
        alert.buttons[1].keyEquivalent = ""
        alert.buttons[1].hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.isPresentingConfirmation = false
            if response == .alertSecondButtonReturn { completion() }
        }
    }

    private func showFailure(_ message: String) {
        feedback.textColor = .systemRed
        feedback.stringValue = message
        refresh()
    }

    private func didChange(_ message: String) {
        feedback.textColor = .secondaryLabelColor
        feedback.stringValue = message
        refresh()
        onChange?()
    }
}

@MainActor
final class SavedLayoutNamePrompt: NSObject, NSTextFieldDelegate {
    private let existingNames: [String]
    private let alert = NSAlert()
    private let field = NSTextField()
    private let validation = NSTextField(wrappingLabelWithString: "")

    init(existingNames: [String]) {
        self.existingNames = existingNames
        super.init()
        alert.messageText = "Save current layout"
        alert.informativeText = "Give this workspace setup a name so you can restore it later."
        alert.addButton(withTitle: "Save layout")
        alert.addButton(withTitle: "Cancel")
        field.placeholderString = "e.g. Daily setup"
        field.font = NativeTheme.font(ofSize: 13)
        field.delegate = self
        field.setAccessibilityLabel("Saved layout name")
        validation.font = NativeTheme.font(ofSize: 11)
        validation.textColor = .secondaryLabelColor
        let accessory = NSStackView(views: [field, validation])
        accessory.orientation = .vertical
        accessory.alignment = .leading
        accessory.spacing = 8
        accessory.frame = NSRect(x: 0, y: 0, width: 340, height: 68)
        field.widthAnchor.constraint(equalToConstant: 340).isActive = true
        field.heightAnchor.constraint(equalToConstant: 26).isActive = true
        validation.widthAnchor.constraint(equalTo: field.widthAnchor).isActive = true
        alert.accessoryView = accessory
        validate()
    }

    func present(in window: NSWindow, completion: @escaping (String?) -> Void) {
        alert.beginSheetModal(for: window) { [self] response in
            completion(response == .alertFirstButtonReturn ? field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
        }
        alert.window.makeFirstResponder(field)
    }

    func controlTextDidChange(_ notification: Notification) { validate() }

    private func validate() {
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = existingNames.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        alert.buttons[0].isEnabled = !name.isEmpty && !duplicate
        validation.stringValue = name.isEmpty ? "Enter a layout name." : duplicate ? "A saved layout already uses this name." : "Ready to save your current workspace setup."
        validation.textColor = duplicate ? .systemRed : .secondaryLabelColor
    }
}
