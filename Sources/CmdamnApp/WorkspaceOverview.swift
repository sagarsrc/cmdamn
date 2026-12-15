import AppKit
import CmdamnCore

private let overviewWindowPasteboardType = NSPasteboard.PasteboardType("com.sagarsarkale.cmdamn.overview-window")

private struct OverviewGroup {
    let number: Int
    let id: UUID?
    let name: String
    let windows: [WindowItem]
    let isActive: Bool
}

private struct OverviewDragPayload: Codable {
    let windowID: UInt32
    let processID: Int32

    @MainActor static func read(_ info: NSDraggingInfo) -> OverviewDragPayload? {
        guard info.draggingSource is OverviewWindowRow,
              let data = info.draggingPasteboard.data(forType: overviewWindowPasteboardType) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

private final class FlippedOverviewDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// The pane itself accepts drops, including its header and empty space.
private final class OverviewDropTarget: NSView {
    var onValidate: ((OverviewDragPayload) -> Bool)?
    var onDrop: ((OverviewDragPayload) -> Bool)?
    var drawsSurface = true { didSet { updateBorder(highlight: false) } }
    var active = false { didSet { updateBorder(highlight: false) } }
    var destination = false { didSet { updateBorder(highlight: false) } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NativeTheme.surface.cgColor
        updateBorder(highlight: false)
        registerForDraggedTypes([overviewWindowPasteboardType])
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder(highlight: false)
    }
    private func updateBorder(highlight: Bool) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
        layer?.borderWidth = highlight || destination ? 2 : 1
        layer?.borderColor = (highlight || destination ? NativeTheme.accent : drawsSurface && active ? NativeTheme.rule : NSColor.clear).cgColor
        layer?.backgroundColor = (highlight ? NativeTheme.selection : drawsSurface ? NativeTheme.surface : .clear).cgColor
        }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let valid = OverviewDragPayload.read(sender).map { onValidate?($0) == true } ?? false
        updateBorder(highlight: valid)
        return valid ? .move : []
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { updateBorder(highlight: false) }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        OverviewDragPayload.read(sender).map { onValidate?($0) == true } ?? false
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { updateBorder(highlight: false) }
        guard let payload = OverviewDragPayload.read(sender) else { return false }
        return onDrop?(payload) == true
    }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) { updateBorder(highlight: false) }
}

/// Clicks activate on mouse-up; only a deliberate movement begins a drag.
private final class OverviewWindowRow: NSView, NSDraggingSource {
    let item: WindowItem
    var onActivate: (() -> Void)?
    var onSelect: (() -> Void)?
    var onDragState: ((Bool) -> Void)?
    private var downEvent: NSEvent?
    private var dragging = false

    private var tracking: NSTrackingArea?
    private let hoverEnabled: Bool
    var selected = false { didSet { updateSelectionAppearance() } }

    init(item: WindowItem, group: OverviewGroup, groups: [OverviewGroup], hoverEnabled: Bool) {
        self.item = item
        self.hoverEnabled = hoverEnabled
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.borderWidth = 0
        layer?.borderColor = NSColor.clear.cgColor
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(item.applicationName), \(item.title.isEmpty ? "Untitled window" : item.title). In \(group.name). Select, then press a workspace number to move. Return opens.")
        let icon = NSImageView(image: NSRunningApplication(processIdentifier: item.processIdentifier)?.icon ?? NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)!)
        icon.imageScaling = .scaleProportionallyDown
        icon.widthAnchor.constraint(equalToConstant: 32).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let title = NSTextField(labelWithString: item.title.isEmpty ? "Untitled window" : item.title)
        title.font = NativeTheme.font(ofSize: 13, weight: .medium)
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let app = NSTextField(labelWithString: item.applicationName)
        app.font = NativeTheme.font(ofSize: 12)
        app.textColor = .secondaryLabelColor
        app.lineBreakMode = .byTruncatingTail
        let labels = NSStackView(views: [title, app])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 3
        labels.setContentHuggingPriority(.init(1), for: .horizontal)
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let content = NSStackView(views: [icon, labels])
        content.orientation = .horizontal
        content.distribution = .fill
        content.alignment = .centerY
        content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 52),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        toolTip = "Click to select, double-click to open, or drag to a workspace. \(item.applicationName): \(item.title)"
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func accessibilityPerformPress() -> Bool { onSelect?(); return true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 49 { onActivate?() }
        else { super.keyDown(with: event) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        return self
    }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
        super.updateTrackingAreas()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateSelectionAppearance()
    }
    private func updateSelectionAppearance(hover: Bool = false) {
        effectiveAppearance.performAsCurrentDrawingAppearance {
        layer?.borderWidth = selected ? 1 : 0
        layer?.borderColor = (selected ? NativeTheme.selectionBorder : NSColor.clear).cgColor
        layer?.backgroundColor = selected ? NativeTheme.selection.cgColor : hover ? NativeTheme.hover.cgColor : NSColor.clear.cgColor
        }
        setAccessibilityValue(selected ? "Selected window" : "")
    }
    override func mouseEntered(with event: NSEvent) { updateSelectionAppearance(hover: hoverEnabled) }
    override func mouseExited(with event: NSEvent) { updateSelectionAppearance() }
    override func mouseDown(with event: NSEvent) {
        onSelect?()
        downEvent = event
        dragging = false
        // Keep this row alive between mouse-down and crossing the drag threshold.
        onDragState?(true)
        window?.makeFirstResponder(self)
    }
    override func mouseDragged(with event: NSEvent) {
        guard !dragging, let start = downEvent,
              hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y) >= 6 else { return }
        let payload = OverviewDragPayload(windowID: item.id, processID: item.processIdentifier)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        let pasteboard = NSPasteboardItem()
        pasteboard.setData(data, forType: overviewWindowPasteboardType)
        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboard)
        let image = NSImage(size: bounds.size)
        if let bitmap = bitmapImageRepForCachingDisplay(in: bounds) {
            cacheDisplay(in: bounds, to: bitmap)
            image.addRepresentation(bitmap)
        }
        draggingItem.setDraggingFrame(bounds, contents: image)
        dragging = true
        onDragState?(true)
        let session = beginDraggingSession(with: [draggingItem], event: start, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }
    override func mouseUp(with event: NSEvent) {
        let shouldActivate = downEvent != nil && !dragging && bounds.contains(convert(event.locationInWindow, from: nil))
        downEvent = nil
        if shouldActivate && event.clickCount == 2 { onActivate?() }
        if !dragging { onDragState?(false) }
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { context == .withinApplication ? .move : [] }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        downEvent = nil
        dragging = false
        onDragState?(false)
    }

}

private final class WorkspaceOverviewPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onKeyDown: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            if event.keyCode == 53, !(firstResponder is NSTextView) { onEscape?(); return }
            if onKeyDown?(event) == true { return }
        }
        super.sendEvent(event)
    }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

@MainActor
private final class WorkspaceOverviewViewController: NSViewController, NSSearchFieldDelegate {
    var onActivate: ((OverviewGroup, WindowItem) -> Void)?
    var onDismiss: (() -> Void)?
    var onSettings: (() -> Void)?
    var onSave: (() -> Void)?
    var onNavigate: ((WorkspaceManager.Section) -> Void)?
    var onNewWorkspace: (() -> Void)?
    var onWorkspaceAction: ((UUID, String) -> Void)?
    var onWorkspaceRename: ((UUID, String) -> Void)?
    private var workspaceNameFields: [WorkspaceNameField] = []
    var isEditingWorkspaceName: Bool { workspaceNameFields.contains { $0.currentEditor() != nil } }
    var onUndo: (() -> Void)?
    var onValidate: ((OverviewDragPayload, UUID?) -> Bool)?
    var onDrop: ((OverviewDragPayload, UUID?) -> Bool)?
    var onDragState: ((Bool) -> Void)?
    private let navigation = WorkspaceNavigationView()
    private let leftPane = OverviewDropTarget()
    private let rightPane = NativeSurfaceView(fill: NativeTheme.surface, radius: 14)
    private let leftStack = NSStackView()
    private let rightStack = NSStackView()
    private let leftHeader = NSStackView()
    private let rightHeader = NSStackView()
    private let leftScroll = NSScrollView()
    private let rightScroll = NSScrollView()
    private let feedback = NSTextField(labelWithString: "")
    private let search = NSSearchField()
    private let moveBar = NSStackView()
    private var allGroups: [OverviewGroup] = []
    private var visibleGroups: [OverviewGroup] = []
    private var rowViews: [UInt32: OverviewWindowRow] = [:]
    private var workspaceTargets: [OverviewDropTarget] = []
    private var moveButtons: [NSButton] = []
    private var keyboardState = OverviewKeyboardState()

    override func loadView() {
        let root = NativeSurfaceView(fill: NativeTheme.canvas)
        root.acceptsKeyboardFocus = true
        root.wantsLayer = true
        root.layer?.backgroundColor = NativeTheme.canvas.cgColor
        NativeTheme.applyWindowSurface(content: root)
        navigation.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(navigation)
        navigation.onSelect = { [weak self] destination in
            if let section = destination.section { self?.onNavigate?(section) }
        }
        NSLayoutConstraint.activate([
            navigation.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            navigation.topAnchor.constraint(equalTo: root.topAnchor),
            navigation.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            navigation.widthAnchor.constraint(equalToConstant: WorkspaceNavigationView.width),
        ])
        let title = text("Windows", size: 22, weight: .semibold)
        search.placeholderString = "Find a window"
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.widthAnchor.constraint(equalToConstant: 240).isActive = true
        let close = NSButton(title: "Done", target: self, action: #selector(closeOverview))
        let header = NSStackView(views: [title, spacer(), search, close])
        NativeTheme.styleButton(close)
        header.spacing = 12
        header.alignment = .centerY
        let save = NSButton(title: "Save layout  ⌘S", target: self, action: #selector(saveLayout))
        NativeTheme.styleButton(save)
        save.toolTip = "Save the current workspace layout (Command-S)"
        let add = NSButton(title: "+ Workspace", target: self, action: #selector(newWorkspace))
        NativeTheme.styleButton(add)
        header.insertArrangedSubview(save, at: 2)
        header.insertArrangedSubview(add, at: 3)
        let hint = NSStackView(views: [
            keyHint(["↑", "↓"], "Select window", help: "Press Up or Down to select windows across panes. Option-Up/Down jumps between workspaces."),
            keyHint(["⌥↑", "⌥↓"], "Browse workspaces", help: "Option-Up/Down jumps between workspace groups. Tab or Left/Right switches panes."),
            keyHint(["Return ↩"], "Open window", help: "Press Return to focus the selected window."),
            keyHint(["1–9"], "Move to workspace", help: "Press a workspace’s number to move the selected window there."),
            keyHint(["0"], "Unassign", help: "Press zero to move the selected window to Uncategorized."),
            keyHint(["cmd", "Z"], "Undo move", help: "Hold Command and press Z to undo the last window move."),
        ])
        hint.distribution = .fillEqually
        hint.spacing = 12
        hint.alignment = .centerY
        hint.translatesAutoresizingMaskIntoConstraints = false
        let instructions = NativeSurfaceView(fill: NativeTheme.surface, radius: 10)
        instructions.addSubview(hint)
        NSLayoutConstraint.activate([
            hint.leadingAnchor.constraint(equalTo: instructions.leadingAnchor, constant: 12),
            hint.trailingAnchor.constraint(equalTo: instructions.trailingAnchor, constant: -12),
            hint.topAnchor.constraint(equalTo: instructions.topAnchor, constant: 10),
            hint.bottomAnchor.constraint(equalTo: instructions.bottomAnchor, constant: -10),
        ])
        feedback.font = NativeTheme.font(ofSize: 13)
        feedback.textColor = .secondaryLabelColor
        feedback.lineBreakMode = .byTruncatingMiddle
        feedback.stringValue = "Select a window, then press its destination number."
        moveBar.orientation = .horizontal
        moveBar.spacing = 8
        moveBar.alignment = .centerY
        let footer = NSStackView(views: [moveBar, feedback])
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 7
        [header, instructions, leftPane, rightPane, footer].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview($0)
        }
        configurePane(leftPane, header: leftHeader, scroll: leftScroll, stack: leftStack)
        configurePane(rightPane, header: rightHeader, scroll: rightScroll, stack: rightStack)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: navigation.trailingAnchor, constant: 22),
            header.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            instructions.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            instructions.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            instructions.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 12),
            leftPane.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            leftPane.topAnchor.constraint(equalTo: instructions.bottomAnchor, constant: 12),
            leftPane.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -16),
            rightPane.leadingAnchor.constraint(equalTo: leftPane.trailingAnchor, constant: 16),
            rightPane.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            rightPane.topAnchor.constraint(equalTo: leftPane.topAnchor),
            rightPane.bottomAnchor.constraint(equalTo: leftPane.bottomAnchor),
            leftPane.widthAnchor.constraint(equalTo: rightPane.widthAnchor),
            footer.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
        ])
        view = root
    }

    private func configurePane(_ pane: NSView, header: NSStackView, scroll: NSScrollView, stack: NSStackView) {
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 4
        header.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(header)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        let document = FlippedOverviewDocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(scroll)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -12),
            header.topAnchor.constraint(equalTo: pane.topAnchor, constant: 12),
            header.heightAnchor.constraint(equalToConstant: 28),
            scroll.leadingAnchor.constraint(equalTo: pane.leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            scroll.bottomAnchor.constraint(equalTo: pane.bottomAnchor, constant: -8),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
    }

    func render(groups: [OverviewGroup], hoverSelectionEnabled: Bool) {
        _ = view
        allGroups = groups
        renderFiltered()
    }

    private func renderFiltered(preferFirstResult: Bool = false) {
        let query = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        visibleGroups = allGroups.map { group in
            OverviewGroup(number: group.number, id: group.id, name: group.name,
                          windows: group.windows.filter { query.isEmpty || ($0.applicationName + " " + $0.title).localizedCaseInsensitiveContains(query) },
                          isActive: group.isActive)
        }
        keyboardState.update(uncategorized: visibleGroups.first?.windows.map(\.id) ?? [],
                             categorized: visibleGroups.dropFirst().flatMap { $0.windows.map(\.id) },
                             destinations: allGroups.compactMap(\.id),
                             activeDestination: allGroups.first { $0.isActive && $0.id != nil }?.id,
                             workspaceWindows: visibleGroups.dropFirst().map { $0.windows.map(\.id) })
        // New searches begin with unassigned matches. Ordinary refreshes and
        // moves keep the source pane, including an empty source after sorting.
        if preferFirstResult {
            keyboardState.focus(visibleGroups.first?.windows.isEmpty == false ? .uncategorized : .categorized)
        }
        let leftOffset = leftScroll.contentView.bounds.origin
        let rightOffset = rightScroll.contentView.bounds.origin
        rowViews.removeAll()
        workspaceTargets.removeAll()
        for stack in [leftHeader, rightHeader, leftStack, rightStack, moveBar] { clear(stack) }
        moveButtons.removeAll()
        workspaceNameFields.removeAll()
        guard let unassigned = visibleGroups.first else { return }
        leftPane.active = unassigned.isActive
        leftPane.onValidate = { [weak self] payload in self?.onValidate?(payload, nil) == true }
        leftPane.onDrop = { [weak self] payload in self?.onDrop?(payload, nil) == true }
        leftHeader.addArrangedSubview(heading(unassigned))
        let workspaceHeading = NSStackView(views: [text("Workspaces", size: 14, weight: .semibold), spacer(), text("\(allGroups.count - 1) total", size: 13, secondary: true)])
        workspaceHeading.alignment = .centerY
        rightHeader.addArrangedSubview(workspaceHeading)
        workspaceHeading.widthAnchor.constraint(equalTo: rightHeader.widthAnchor).isActive = true
        if unassigned.windows.isEmpty { addEmpty(query.isEmpty ? "All windows are assigned." : "No matching windows.", to: leftStack) }
        for item in unassigned.windows { addRow(item, group: unassigned, to: leftStack) }
        for group in visibleGroups.dropFirst() {
            if !query.isEmpty && group.windows.isEmpty { continue }
            if !rightStack.arrangedSubviews.isEmpty {
                let divider = NSBox()
                divider.boxType = .separator
                rightStack.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: rightStack.widthAnchor).isActive = true
            }
            let target = OverviewDropTarget()
            workspaceTargets.append(target)
            target.drawsSurface = false
            target.active = group.isActive
            target.onValidate = { [weak self] payload in self?.onValidate?(payload, group.id) == true }
            target.onDrop = { [weak self] payload in self?.onDrop?(payload, group.id) == true }
            let content = NSStackView()
            content.orientation = .vertical
            content.alignment = .leading
            content.spacing = 2
            content.translatesAutoresizingMaskIntoConstraints = false
            target.addSubview(content)
            content.addArrangedSubview(heading(group))
            if group.windows.isEmpty { addEmpty("Drop a window here", to: content) }
            for item in group.windows { addRow(item, group: group, to: content) }
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: target.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: target.trailingAnchor),
                content.topAnchor.constraint(equalTo: target.topAnchor, constant: 0),
                content.bottomAnchor.constraint(equalTo: target.bottomAnchor, constant: -8),
            ])
            rightStack.addArrangedSubview(target)
            target.widthAnchor.constraint(equalTo: rightStack.widthAnchor).isActive = true
        }
        if allGroups.count == 1 { addEmpty("Create a workspace to start sorting.", to: rightStack) }
        moveBar.addArrangedSubview(text("Move to", size: 13, secondary: true))
        for group in allGroups {
            let button = NSButton(title: "\(group.number)  \(group.name)", target: self, action: #selector(moveToNumber(_:)))
            button.tag = group.number
            NativeTheme.styleButton(button)
            button.setAccessibilityLabel("Move selected window to \(group.name), key \(group.number)")
            moveBar.addArrangedSubview(button)
            moveButtons.append(button)
        }
        view.layoutSubtreeIfNeeded()
        leftScroll.contentView.scroll(to: leftOffset)
        rightScroll.contentView.scroll(to: rightOffset)
        updateSelection(scroll: false)
    }

    private func addRow(_ item: WindowItem, group: OverviewGroup, to stack: NSStackView) {
        let row = OverviewWindowRow(item: item, group: group, groups: allGroups, hoverEnabled: false)
        row.onActivate = { [weak self] in self?.onActivate?(group, item) }
        row.onSelect = { [weak self, weak row] in
            _ = self?.keyboardState.selectWindow(item.id)
            self?.view.window?.makeFirstResponder(row)
            self?.updateSelection(scroll: false)
        }
        row.onDragState = { [weak self] active in self?.onDragState?(active) }
        rowViews[item.id] = row
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func heading(_ group: OverviewGroup) -> NSStackView {
        let row = NSStackView()
        if let id = group.id {
            row.addArrangedSubview(text("\(group.number)", size: 14, secondary: true))
            let name = WorkspaceNameField(name: group.name)
            workspaceNameFields.append(name)
            name.onRename = { [weak self] value in self?.onWorkspaceRename?(id, value) }
            row.addArrangedSubview(name)
        } else {
            row.addArrangedSubview(text("Uncategorized", size: 14, weight: .semibold))
        }
        row.addArrangedSubview(spacer())
        if group.isActive { row.addArrangedSubview(text("Active", size: 12, secondary: true)) }
        row.addArrangedSubview(text("\(group.windows.count) \(group.windows.count == 1 ? "window" : "windows")", size: 13, secondary: true))
        if let id = group.id {
            let settings = NSButton(image: NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)!, target: self, action: #selector(workspaceSettings(_:)))
            settings.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
            settings.isBordered = false
            settings.contentTintColor = .secondaryLabelColor
            settings.toolTip = "Settings for \(group.name)"
            settings.setAccessibilityLabel("Settings for \(group.name)")
            settings.widthAnchor.constraint(equalToConstant: 28).isActive = true
            settings.heightAnchor.constraint(equalToConstant: 28).isActive = true
            row.addArrangedSubview(settings)
        }
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    @objc private func workspaceSettings(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let id = UUID(uuidString: raw) else { return }
        onWorkspaceAction?(id, "settings")
    }

    func controlTextDidChange(_ notification: Notification) { renderFiltered(preferFirstResult: true) }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if isEditingWorkspaceName {
            if flags == .command, event.charactersIgnoringModifiers == "a", let editor = view.window?.firstResponder as? NSTextView {
                editor.selectAll(nil)
                return true
            }
            return false
        }
        let editing = view.window?.firstResponder is NSTextView
        if flags == .command && event.charactersIgnoringModifiers == "," { onSettings?(); return true }
        if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "z" && !editing { onUndo?(); return true }
        if editing {
            if flags.isEmpty && [125, 126, 36, 48].contains(event.keyCode) {
                view.window?.makeFirstResponder(view)
                if event.keyCode == 125 || event.keyCode == 126 { updateSelection(scroll: true); return true }
            } else { return false }
        }
        if flags == .command && (event.keyCode == 124 || event.keyCode == 123) {
            if event.keyCode == 123 { move(number: 0) }
            else if let id = keyboardState.destinationID, let group = allGroups.first(where: { $0.id == id }) { move(number: group.number) }
            return true
        }
        if flags == .option && [125, 126].contains(event.keyCode) {
            keyboardState.moveWorkspace(by: event.keyCode == 125 ? 1 : -1)
            updateSelection(scroll: true)
            return true
        }
        guard flags.isEmpty || (flags == .shift && event.keyCode == 48) else { return false }
        switch event.keyCode {
        case 125: keyboardState.moveSelection(by: 1)
        case 126: keyboardState.moveSelection(by: -1)
        case 123: keyboardState.focus(.uncategorized)
        case 124: keyboardState.focus(.categorized)
        case 48: keyboardState.focus(keyboardState.pane == .uncategorized ? .categorized : .uncategorized)
        case 36:
            if let item = selectedItem, let group = visibleGroups.first(where: { $0.windows.contains { $0.id == item.id } }) { onActivate?(group, item) }
            return true
        default:
            if let number = Int(event.charactersIgnoringModifiers ?? ""), (0...9).contains(number) { move(number: number); return true }
            if let typed = event.characters, !typed.isEmpty, typed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
                search.stringValue += typed
                view.window?.makeFirstResponder(search)
                if let editor = view.window?.firstResponder as? NSTextView {
                    editor.setSelectedRange(NSRange(location: search.stringValue.utf16.count, length: 0))
                }
                renderFiltered(preferFirstResult: true)
                return true
            }
            return false
        }
        updateSelection(scroll: true)
        return true
    }

    var selectedItem: WindowItem? {
        visibleGroups.lazy.flatMap(\.windows).first { $0.id == keyboardState.selectedWindowID }
    }

    private func updateSelection(scroll: Bool) {
        for (id, row) in rowViews { row.selected = id == keyboardState.selectedWindowID }
        for (index, target) in workspaceTargets.enumerated() {
            target.destination = keyboardState.selectedWindowID == nil && keyboardState.selectedWorkspaceIndex == index
        }
        let source = visibleGroups.first { $0.windows.contains { $0.id == keyboardState.selectedWindowID } }
        for button in moveButtons { button.isEnabled = selectedItem != nil && button.tag != source?.number }
        if scroll, let id = keyboardState.selectedWindowID, let row = rowViews[id] {
            view.layoutSubtreeIfNeeded()
            row.scrollToVisible(row.bounds.insetBy(dx: 0, dy: -8))
        } else if scroll, let index = keyboardState.selectedWorkspaceIndex, workspaceTargets.indices.contains(index) {
            view.layoutSubtreeIfNeeded()
            let target = workspaceTargets[index]
            target.scrollToVisible(target.bounds)
        }
    }

    @objc private func moveToNumber(_ sender: NSButton) { move(number: sender.tag) }
    private func move(number: Int) {
        guard let request = keyboardState.moveRequest(number: number), let item = selectedItem else { return }
        let source = visibleGroups.first { $0.windows.contains { $0.id == item.id } }
        guard source?.id != request.workspaceID else { return }
        keyboardState.prepareForMove(windowID: item.id)
        if onDrop?(OverviewDragPayload(windowID: item.id, processID: item.processIdentifier), request.workspaceID) != true { keyboardState.cancelPreparedMove() }
        updateSelection(scroll: true)
        view.window?.makeFirstResponder(view)
    }

    func showMoveResult(_ message: String) { feedback.stringValue = message }
    func prepareForShow(preferredWindowID: UInt32? = nil) {
        if let preferredWindowID { _ = keyboardState.selectWindow(preferredWindowID) }
        navigation.selected = .windows
        if selectedItem == nil && visibleGroups.first?.windows.isEmpty == true { keyboardState.focus(.categorized) }
        updateSelection(scroll: true)
        view.window?.makeFirstResponder(view)
    }
    func clearSearch() { search.stringValue = ""; keyboardState.focus(.uncategorized); renderFiltered() }
    private func addEmpty(_ message: String, to stack: NSStackView) {
        let label = text(message, size: 13, secondary: true)
        stack.addArrangedSubview(label)
        label.heightAnchor.constraint(greaterThanOrEqualToConstant: 42).isActive = true
    }
    private func text(_ value: String, size: CGFloat, weight: NSFont.Weight = .regular, secondary: Bool = false) -> NSTextField {
        let label = NSTextField(labelWithString: value)
        label.font = NativeTheme.font(ofSize: size, weight: weight)
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
    private func spacer() -> NSView { let view = NSView(); view.setContentHuggingPriority(.defaultLow, for: .horizontal); return view }
    private func clear(_ stack: NSStackView) { stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() } }
    @objc private func openSettings() { onSettings?() }
    @objc private func newWorkspace() { onNewWorkspace?() }
    private func keyHint(_ keys: [String], _ title: String, help: String) -> NSView {
        let caps = keys.map { key -> NSView in
            let cap = NativeSurfaceView(fill: NativeTheme.canvas, stroke: NativeTheme.rule, radius: 5)
            let keyLabel = NSTextField(labelWithString: key)
            keyLabel.font = .systemFont(ofSize: 14, weight: .semibold)
            keyLabel.translatesAutoresizingMaskIntoConstraints = false
            cap.addSubview(keyLabel)
            NSLayoutConstraint.activate([
                keyLabel.leadingAnchor.constraint(equalTo: cap.leadingAnchor, constant: 8),
                keyLabel.trailingAnchor.constraint(equalTo: cap.trailingAnchor, constant: -8),
                keyLabel.centerYAnchor.constraint(equalTo: cap.centerYAnchor),
                cap.heightAnchor.constraint(equalToConstant: 28),
                cap.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),
            ])
            return cap
        }
        let chord = NSStackView(views: caps)
        chord.spacing = 4
        chord.alignment = .centerY
        let label = text(title, size: 13, weight: .medium, secondary: true)
        let group = NSStackView(views: [label, chord])
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = 6
        group.toolTip = help
        group.setAccessibilityLabel(help)
        return group
    }
    @objc private func saveLayout() { onSave?() }
    @objc private func closeOverview() { onDismiss?() }
}

@MainActor
final class WorkspaceOverviewController {
    var settingsProvider: ((WorkspaceOverviewController, WorkspaceManager.Section) -> NSView)?
    var onSaveLayout: ((NSWindow) -> Void)?
    var onWorkspaceSettings: ((UUID, NSWindow) -> Void)?
    var isVisible: Bool { panel.isVisible }
    private var settingsVisible = false
    private var lastMove: (payload: OverviewDragPayload, source: UUID?)?
    private let panel: WorkspaceOverviewPanel
    private let viewController = WorkspaceOverviewViewController()
    private let store: WorkspaceStore
    private let provider: WindowProvider
    private var refreshTimer: Timer?
    private var dragInProgress = false
    private var refreshPending = false
    private var hoverSelectionEnabled = true
    private var lastWindows: [WindowItem] = []
    private var lastMembership = ""

    init(store: WorkspaceStore, provider: WindowProvider = .shared) {
        self.store = store
        self.provider = provider
        panel = WorkspaceOverviewPanel(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780), styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "Workspace Overview"
        panel.setAccessibilityTitle("Workspace Overview")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentViewController = viewController
        panel.onEscape = { [weak self] in
            guard let self else { return }
            if self.settingsVisible { self.showWindows() } else { self.hide() }
        }
        panel.onKeyDown = { [weak self] event in
            guard let self, self.panel.attachedSheet == nil else { return false }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags == .command && event.charactersIgnoringModifiers?.lowercased() == "s" {
                self.onSaveLayout?(self.panel)
                return true
            }
            guard !self.settingsVisible else { return false }
            return self.viewController.handleKeyDown(event)
        }
        viewController.onDismiss = { [weak self] in self?.hide() }
        viewController.onSettings = { [weak self] in self?.showSettings() }
        viewController.onNavigate = { [weak self] section in self?.showSettings(section: section) }
        viewController.onSave = { [weak self] in
            guard let self else { return }
            self.onSaveLayout?(self.panel)
        }
        viewController.onWorkspaceRename = { [weak self] id, name in self?.renameWorkspace(id, name: name) }
        viewController.onWorkspaceAction = { [weak self] id, action in
            guard let self else { return }
            switch action {
            case "settings": self.onWorkspaceSettings?(id, self.panel)
            default: break
            }
        }
        viewController.onNewWorkspace = { [weak self] in self?.createWorkspace() }
        viewController.onUndo = { [weak self] in self?.undoMove() }
        viewController.onActivate = { [weak self] group, item in
            guard let self else { return }
            if let id = group.id { self.store.activate(id: id) } else { self.store.activateUncategorized() }
            self.provider.activate(item)
            self.hide()
        }
        viewController.onValidate = { [weak self] payload, destination in self?.validWindow(payload, destination: destination) != nil }
        viewController.onDrop = { [weak self] payload, destination in self?.move(payload, to: destination) == true }
        viewController.onDragState = { [weak self] active in
            guard let self else { return }
            self.dragInProgress = active
            if !active && self.refreshPending { self.refresh(force: true) }
        }
    }

    private func validWindow(_ payload: OverviewDragPayload, destination: UUID?) -> WindowItem? {
        if let destination, !store.groups.contains(where: { $0.id == destination }) { return nil }
        return provider.cachedWindows.first { $0.id == payload.windowID && $0.processIdentifier == payload.processID }
    }
    private func move(_ payload: OverviewDragPayload, to destination: UUID?) -> Bool {
        guard let window = validWindow(payload, destination: destination) else {
            viewController.showMoveResult("That window is no longer available. Refreshing the list…")
            refresh(force: true)
            return false
        }
        let current = store.owner(of: window, excluding: nil, from: provider.cachedWindows)?.id
        guard current != destination else { return true }
        guard store.move(window, to: destination) else { return false }
        lastMove = (payload, current)
        let name = destination.flatMap { id in store.groups.first { $0.id == id }?.name } ?? "Uncategorized"
        viewController.showMoveResult("Moved \(window.applicationName) to \(name).  ⌘Z Undo")
        refresh(force: true)
        return true
    }
    private func refresh(force: Bool = false) {
        guard !settingsVisible, !viewController.isEditingWorkspaceName, panel.isVisible || force else { return }
        if dragInProgress { refreshPending = true; return }
        refreshPending = false
        let windows = provider.cachedWindows
        let membership = store.groups.map { group in "\(group.id):\(group.name):\(store.windows(in: group.id, from: windows).map(\.id))" }.joined(separator: "|") + "active:\(store.activeID?.uuidString ?? "0")"
        guard force || windows != lastWindows || membership != lastMembership else { return }
        lastWindows = windows
        lastMembership = membership
        let groups = [OverviewGroup(number: 0, id: nil, name: "Uncategorized", windows: store.uncategorizedWindows(from: windows), isActive: store.isUncategorizedActive)] + store.groups.enumerated().map { index, group in
            OverviewGroup(number: index + 1, id: group.id, name: group.name, windows: store.windows(in: group.id, from: windows), isActive: store.activeID == group.id)
        }
        viewController.render(groups: groups, hoverSelectionEnabled: hoverSelectionEnabled)
    }
    func show(hoverSelectionEnabled: Bool, preferredWindowID: UInt32? = nil) {
        let previousSelection = viewController.selectedItem?.id
        self.hoverSelectionEnabled = hoverSelectionEnabled
        settingsVisible = false
        panel.contentViewController = viewController
        viewController.clearSearch()
        dragInProgress = false
        refreshPending = false
        store.reload()
        _ = provider.currentWindows()
        refresh(force: true)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            let size = NSSize(width: min(1180, frame.width - 48), height: min(780, frame.height - 48))
            panel.setContentSize(size)
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        viewController.prepareForShow(preferredWindowID: preferredWindowID ?? previousSelection)
        if refreshTimer == nil {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }
    func showSaveFeedback(_ message: String) { viewController.showMoveResult(message) }

    func showSettings(section: WorkspaceManager.Section = .shortcuts) {
        guard let content = settingsProvider?(self, section) else { return }
        settingsVisible = true
        let frame = panel.frame
        panel.contentViewController = nil
        content.frame = NSRect(origin: .zero, size: frame.size)
        content.autoresizingMask = [.width, .height]
        panel.contentView = content
        panel.setFrame(frame, display: true)
        panel.makeFirstResponder(content)
    }

    func showWindows() {
        settingsVisible = false
        let frame = panel.frame
        viewController.view.frame = NSRect(origin: .zero, size: frame.size)
        panel.contentViewController = viewController
        panel.setFrame(frame, display: true)
        _ = provider.currentWindows()
        refresh(force: true)
        viewController.prepareForShow()
    }

    private func createWorkspace() {
        let prompt = NSAlert()
        prompt.messageText = "New workspace"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "Workspace name"
        prompt.accessoryView = field
        prompt.addButton(withTitle: "Create")
        prompt.addButton(withTitle: "Cancel")
        prompt.window.initialFirstResponder = field
        prompt.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            _ = self.store.create(name: field.stringValue)
            self.refresh(force: true)
        }
    }

    private func renameWorkspace(_ id: UUID, name: String) {
        guard let group = store.groups.first(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !store.groups.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            viewController.showMoveResult("Use a nonempty, unique workspace name.")
            refresh(force: true)
            return
        }
        _ = store.saveWorkspace(id: id, name: trimmed, windows: [], appBundleIDs: group.appBundleIDs, preservedMembers: group.members)
        refresh(force: true)
    }
    private func undoMove() {
        guard let move = lastMove else { return }
        guard let item = validWindow(move.payload, destination: move.source), store.move(item, to: move.source) else {
            lastMove = nil
            return
        }
        lastMove = nil
        viewController.showMoveResult("Move undone.")
        refresh(force: true)
    }

    func hide() {
        dragInProgress = false
        refreshPending = false
        panel.orderOut(nil)
        refreshTimer?.invalidate()
        refreshTimer = nil
    }
}

@MainActor
private final class WorkspaceNameField: NSTextField, NSTextFieldDelegate {
    var onRename: ((String) -> Void)?
    private var originalName: String
    private var editingName = false
    init(name: String) {
        originalName = name
        super.init(frame: .zero)
        stringValue = name
        isBordered = false
        drawsBackground = false
        font = .systemFont(ofSize: 14, weight: .semibold)
        textColor = .labelColor
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.borderWidth = 1
        usesSingleLineMode = true
        lineBreakMode = .byTruncatingTail
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
        delegate = self
        toolTip = "\(name) — Click to rename. Return saves; Escape cancels."
        setAccessibilityLabel("Workspace name: \(name)")
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 70).isActive = true
        updateEditingAppearance()
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateEditingAppearance()
    }
    private func updateEditingAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = (editingName ? NativeTheme.accent : NSColor.clear).cgColor
            layer?.backgroundColor = (editingName ? NativeTheme.hover : NSColor.clear).cgColor
        }
    }
    func controlTextDidBeginEditing(_ notification: Notification) {
        editingName = true
        updateEditingAppearance()
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        editingName = false
        updateEditingAppearance()
        let value = stringValue
        guard value != originalName else { return }
        // Finish the field editor callback before rebuilding the group header.
        let rename = onRename
        DispatchQueue.main.async { rename?(value) }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            stringValue = originalName
            textView.string = originalName
            window?.makeFirstResponder(nil)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            window?.makeFirstResponder(nil)
            return true
        }
        return false
    }
}
