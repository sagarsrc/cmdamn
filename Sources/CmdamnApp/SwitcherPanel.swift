import AppKit
import CmdamnCore

enum SwitcherPreferences {
    static let hoverSelectionKey = "switcher.hoverSelection.v1"
}

private final class SwitcherRowView: NSView {
    var selected = false { didSet { layer?.borderWidth = selected ? 1 : 0; needsDisplay = true } }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = selected ? NativeTheme.selection.cgColor : NSColor.clear.cgColor
            layer?.borderColor = NativeTheme.selectionBorder.cgColor
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    var onHover: ((SwitcherRowView) -> Void)?
    var onHoverExit: ((SwitcherRowView) -> Void)?
    var onClick: (() -> Void)?
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { onHover?(self) }
    override func mouseMoved(with event: NSEvent) { onHover?(self) }
    override func mouseExited(with event: NSEvent) { onHoverExit?(self) }
    override func mouseDown(with event: NSEvent) { onClick?() }
}

private final class SwitcherWindowArea: NSView {
    var onScroll: ((NSEvent) -> Bool)?

    override func scrollWheel(with event: NSEvent) {
        if onScroll?(event) != true { super.scrollWheel(with: event) }
    }
}

@MainActor
final class SwitcherPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?

    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        // NSPanel's system shadow follows the rectangular window bounds, while
        // the material surface below is rounded. That mismatch produces bright
        // corner blocks on some wallpapers/displays.
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isMovable = false
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true { return }
        super.sendEvent(event)
    }
}

@MainActor
final class SwitcherViewController: NSViewController, NSSearchFieldDelegate {
    static let maximumVisibleRows = 5
    private static let hoverSelectionDelay = Duration.milliseconds(150)
    private static let rowHeight: CGFloat = 46
    private static let rowSpacing: CGFloat = 2
    private static let rowStride = rowHeight + rowSpacing

    struct WorkspaceTab: Equatable { let name: String; let count: Int }
    var workspaceTabs: [WorkspaceTab] = []
    var selectedWorkspaceIndex = 0
    var onWorkspaceOffset: ((Int) -> Void)?
    var onWorkspaceSelected: ((Int) -> Void)?
    private let workspaceStrip = NSScrollView()
    private let tabStack = NSStackView()
    private var renderedTabs: [WorkspaceTab]?
    private var footerMode: String?
    private var appIcons: [Int32: NSImage] = [:]
    private struct RowKey: Hashable {
        let item: WindowItem
        let external: Bool
        let global: Bool
        let workspace: String?
        let location: String?
    }
    private var rowCache: [RowKey: SwitcherRowView] = [:]
    private var panelWidth: NSLayoutConstraint?
    private var panelHeight: NSLayoutConstraint?
    private let windowArea = SwitcherWindowArea()
    private var viewport = SwitcherViewport()
    private var renderedRows: [Int: SwitcherRowView] = [:]
    private var wheelRemainder: CGFloat = 0

    static func panelSize(in screen: NSRect) -> NSSize {
        NSSize(width: min(520, max(1, screen.width - 32)),
               height: min(368, max(1, screen.height - 48)))
    }

    var onQueryChanged: ((String) -> Void)?
    var onMove: ((Int) -> Void)?
    var onSelectIndex: ((Int) -> Void)?
    var onScrollRows: ((Int) -> Void)?
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    var onToggleScope: (() -> Void)?

    private let effectView = NativeSurfaceView(fill: NativeTheme.canvas, stroke: NativeTheme.rule)
    private let searchField = NSSearchField()
    private let stackView = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: "No matching windows")
    private let heading = NSTextField(labelWithString: "ALL WINDOWS")
    private let footer = NSStackView()
    private let position = NSTextField(labelWithString: "")
    private let scopeButton = NSButton(title: "All windows ⇄ Workspace", target: nil, action: nil)
    private var hoverGate = HoverSelectionGate(x: Double(NSEvent.mouseLocation.x), y: Double(NSEvent.mouseLocation.y))
    private var pendingHover: Task<Void, Never>?
    private weak var hoveredRow: SwitcherRowView?
    var hoverSelectionEnabled = true {
        didSet { if !hoverSelectionEnabled { cancelHoverSelection() } }
    }
    var contextTitle = "All windows"
    var workspaceLabels: [UInt32: String] = [:]
    var locationLabels: [UInt32: WindowLocation.Label] = [:]

    override func loadView() {
        effectView.wantsLayer = true
        effectView.layer?.backgroundColor = NativeTheme.canvas.cgColor
        NativeTheme.applyWindowSurface(content: effectView)
        effectView.layer?.borderWidth = 0.5
        effectView.layer?.borderColor = NativeTheme.rule.cgColor

        searchField.placeholderString = "Search apps and windows"
        searchField.font = NativeTheme.font(ofSize: 16, weight: .medium)
        searchField.focusRingType = .none
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = Self.rowSpacing
        stackView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = NativeTheme.font(ofSize: 15)
        emptyLabel.alignment = .center

        heading.font = NativeTheme.font(ofSize: 13, weight: .semibold)
        heading.textColor = .labelColor
        heading.lineBreakMode = .byTruncatingMiddle
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 14
        position.font = NativeTheme.font(ofSize: 12)
        position.textColor = .secondaryLabelColor
        scopeButton.target = self
        scopeButton.action = #selector(toggleScope)
        scopeButton.bezelStyle = .inline
        scopeButton.font = NativeTheme.font(ofSize: 11)
        let headerSpace = NSView()
        headerSpace.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [heading, headerSpace, scopeButton, position])
        header.orientation = .horizontal
        header.spacing = 18
        let separator = NSBox()
        separator.boxType = .separator
        let footerArea = NSStackView(views: [separator, footer])
        footerArea.orientation = .vertical
        footerArea.alignment = .leading
        footerArea.spacing = 10
        tabStack.orientation = .horizontal
        tabStack.spacing = 4
        tabStack.translatesAutoresizingMaskIntoConstraints = false
        let tabDocument = NSView()
        tabDocument.translatesAutoresizingMaskIntoConstraints = false
        tabDocument.addSubview(tabStack)
        workspaceStrip.documentView = tabDocument
        workspaceStrip.drawsBackground = false
        workspaceStrip.hasHorizontalScroller = true
        workspaceStrip.autohidesScrollers = true
        workspaceStrip.scrollerStyle = .overlay
        workspaceStrip.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            workspaceStrip.heightAnchor.constraint(equalToConstant: 30),
            tabDocument.heightAnchor.constraint(equalTo: workspaceStrip.contentView.heightAnchor),
            tabStack.leadingAnchor.constraint(equalTo: tabDocument.leadingAnchor),
            tabStack.trailingAnchor.constraint(equalTo: tabDocument.trailingAnchor),
            tabStack.topAnchor.constraint(equalTo: tabDocument.topAnchor),
            tabStack.bottomAnchor.constraint(equalTo: tabDocument.bottomAnchor),
        ])
        windowArea.translatesAutoresizingMaskIntoConstraints = false
        windowArea.onScroll = { [weak self] event in self?.handleScroll(event) ?? false }
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        windowArea.addSubview(stackView)
        windowArea.addSubview(emptyLabel)
        let content = NSStackView(views: [workspaceStrip, header, searchField, windowArea, footerArea])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        content.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        content.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(content)
        panelWidth = effectView.widthAnchor.constraint(equalToConstant: 520)
        panelHeight = effectView.heightAnchor.constraint(equalToConstant: 368)

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            content.topAnchor.constraint(equalTo: effectView.topAnchor),
            content.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
            searchField.heightAnchor.constraint(equalToConstant: 36),
            panelWidth!,
            panelHeight!,
            windowArea.widthAnchor.constraint(equalTo: effectView.widthAnchor, constant: -24),
            windowArea.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.rowStride),
            stackView.topAnchor.constraint(equalTo: windowArea.topAnchor),
            stackView.leadingAnchor.constraint(equalTo: windowArea.leadingAnchor),
            stackView.bottomAnchor.constraint(lessThanOrEqualTo: windowArea.bottomAnchor),
            stackView.widthAnchor.constraint(equalTo: effectView.widthAnchor, constant: -24),
            emptyLabel.topAnchor.constraint(equalTo: windowArea.topAnchor, constant: 16),
            emptyLabel.leadingAnchor.constraint(equalTo: windowArea.leadingAnchor),
            workspaceStrip.widthAnchor.constraint(equalTo: stackView.widthAnchor),
            header.widthAnchor.constraint(equalTo: stackView.widthAnchor),
            searchField.widthAnchor.constraint(equalTo: stackView.widthAnchor),
            emptyLabel.widthAnchor.constraint(equalTo: stackView.widthAnchor),
            footerArea.widthAnchor.constraint(equalTo: stackView.widthAnchor),
            separator.widthAnchor.constraint(equalTo: footerArea.widthAnchor),
            footer.widthAnchor.constraint(equalTo: footerArea.widthAnchor),
        ])
        view = effectView
    }

    func render(state: SwitcherState, resetViewport: Bool = false) {
        if resetViewport {
            viewport = SwitcherViewport()
            wheelRemainder = 0
        }
        resetHoverTracking()
        _ = view
        renderWorkspaceTabs()
        let standardTitles = ["ALL WINDOWS": "All windows", "WORKSPACES": "Workspaces", "UNCATEGORIZED": "Uncategorized", "CURRENT APP": "Current app", "WORKSPACE": "Workspace"]
        heading.stringValue = standardTitles[contextTitle] ?? contextTitle
        position.stringValue = state.visibleWindows.count > Self.maximumVisibleRows
            ? "\(state.selectedIndex + 1) / \(state.visibleWindows.count)" : ""
        position.isHidden = position.stringValue.isEmpty
        renderFooter(cycling: state.mode == .cycling)
        scopeButton.title = contextTitle.localizedCaseInsensitiveCompare("All windows") == .orderedSame ? "Search workspace" : "Search all windows"
        searchField.isHidden = state.mode != .searching && state.query.isEmpty
        scopeButton.isHidden = contextTitle.localizedCaseInsensitiveCompare("Workspaces") == .orderedSame
        if searchField.stringValue != state.query { searchField.stringValue = state.query }

        stackView.arrangedSubviews.forEach {
            stackView.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        view.layoutSubtreeIfNeeded()
        let sectionHeight: CGFloat = state.externalSectionStart == nil ? 0 : 26
        let fittingRows = Int((windowArea.bounds.height - sectionHeight + Self.rowSpacing) / Self.rowStride)
        let maximumRows = min(Self.maximumVisibleRows, max(1, fittingRows))
        position.stringValue = state.visibleWindows.count > maximumRows
            ? "\(state.selectedIndex + 1) / \(state.visibleWindows.count)" : ""
        position.isHidden = position.stringValue.isEmpty
        viewport.reveal(selection: state.selectedIndex, count: state.visibleWindows.count,
                        capacity: maximumRows, externalStart: state.externalSectionStart)
        renderedRows.removeAll(keepingCapacity: true)
        var addedExternalHeading = false
        for index in viewport.indices {
            let external = state.externalSectionStart.map { index >= $0 } ?? false
            if external && !addedExternalHeading {
                stackView.addArrangedSubview(makeExternalHeading())
                addedExternalHeading = true
            }
            let row = makeRow(item: state.visibleWindows[index], isSelected: index == state.selectedIndex,
                              index: index, isExternal: external)
            renderedRows[index] = row
            stackView.addArrangedSubview(row)
        }
        emptyLabel.stringValue = state.query.isEmpty && !workspaceTabs.isEmpty ? "No open windows in this workspace" : "No matching windows"
        emptyLabel.isHidden = !state.visibleWindows.isEmpty
        view.layoutSubtreeIfNeeded()
        if tabStack.arrangedSubviews.indices.contains(selectedWorkspaceIndex) {
            tabStack.scrollToVisible(tabStack.arrangedSubviews[selectedWorkspaceIndex].frame)
        }
    }

    func renderSelection(state: SwitcherState, previousIndex: Int) {
        guard let row = renderedRows[state.selectedIndex], let previous = renderedRows[previousIndex] else {
            render(state: state)
            return
        }
        resetHoverTracking()
        previous.selected = false
        row.selected = true
        if !position.isHidden {
            position.stringValue = "\(state.selectedIndex + 1) / \(state.visibleWindows.count)"
        }
    }

    func scrollSelection(by rows: Int, selectedIndex: Int) -> Int? {
        viewport.scroll(by: rows, selection: selectedIndex)
    }

    private func handleScroll(_ event: NSEvent) -> Bool {
        let vertical = event.scrollingDeltaY
        if event.phase == .began || event.phase == .cancelled { wheelRemainder = 0 }
        guard abs(vertical) > abs(event.scrollingDeltaX) else { return false }
        resetHoverTracking()
        if event.hasPreciseScrollingDeltas {
            if wheelRemainder * vertical > 0 { wheelRemainder = 0 }
            wheelRemainder -= vertical
            let rows = Int(wheelRemainder / Self.rowStride)
            if rows != 0 {
                wheelRemainder -= CGFloat(rows) * Self.rowStride
                onScrollRows?(rows)
            }
        } else {
            onScrollRows?(vertical < 0 ? 1 : -1)
        }
        return true
    }

    func setPanelSize(_ size: NSSize) {
        _ = view
        panelWidth?.constant = size.width
        panelHeight?.constant = size.height
    }

    func preparePresentation(windows: [WindowItem]) {
        rowCache = [:]
        let pids = Set(windows.map(\.processIdentifier))
        appIcons = appIcons.filter { pids.contains($0.key) }
    }

    private func renderWorkspaceTabs() {
        workspaceStrip.isHidden = workspaceTabs.isEmpty
        if renderedTabs == workspaceTabs {
            for (index, view) in tabStack.arrangedSubviews.enumerated() {
                guard let button = view as? WorkspaceTabButton else { continue }
                let selected = index == selectedWorkspaceIndex
                if button.selected != selected {
                    button.selected = selected
                    button.font = .systemFont(ofSize: 12, weight: selected ? .semibold : .medium)
                    button.setAccessibilityValue(selected ? "Selected" : "")
                    button.needsDisplay = true
                }
            }
            return
        }
        renderedTabs = workspaceTabs
        tabStack.arrangedSubviews.forEach { tabStack.removeArrangedSubview($0); $0.removeFromSuperview() }
        for (index, tab) in workspaceTabs.enumerated() {
            let button = WorkspaceTabButton(title: tab.name, target: self, action: #selector(selectWorkspaceTab(_:)))
            button.tag = index
            button.selected = index == selectedWorkspaceIndex
            button.toolTip = "\(tab.name), \(tab.count) \(tab.count == 1 ? "window" : "windows")"
            button.setAccessibilityLabel(button.toolTip)
            button.setAccessibilityValue(button.selected ? "Selected" : "")
            button.lineBreakMode = .byTruncatingMiddle
            button.font = .systemFont(ofSize: 12, weight: button.selected ? .semibold : .medium)
            tabStack.addArrangedSubview(button)
            let textWidth = (tab.name as NSString).size(withAttributes: [.font: button.font!]).width
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: min(148, max(64, textWidth + 24))),
                button.heightAnchor.constraint(equalToConstant: 30),
            ])
        }
    }

    @objc private func selectWorkspaceTab(_ button: NSButton) { onWorkspaceSelected?(button.tag) }

    private func renderFooter(cycling: Bool) {
        let mode = "\(cycling)-\(!workspaceTabs.isEmpty)"
        guard footerMode != mode else { return }
        footerMode = mode
        footer.arrangedSubviews.forEach { footer.removeArrangedSubview($0); $0.removeFromSuperview() }
        if cycling {
            if !workspaceTabs.isEmpty {
                footer.spacing = 10
                footer.addArrangedSubview(footerHint(["←", "→"], "Workspace"))
                footer.addArrangedSubview(footerHint(["↑", "↓"], "Window"))
                let spacer = NSView()
                spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
                footer.addArrangedSubview(spacer)
                let search = NSTextField(labelWithString: "Type to search")
                search.font = NativeTheme.font(ofSize: 12)
                search.textColor = .secondaryLabelColor
                search.toolTip = "Release the held modifier to open. Command-comma opens Settings."
                footer.addArrangedSubview(search)
                footer.addArrangedSubview(footerHint(["esc"], "Cancel"))
                return
            }
            let search = NSTextField(labelWithString: "Type to search")
            search.font = NativeTheme.font(ofSize: 13)
            search.textColor = .secondaryLabelColor
            footer.addArrangedSubview(search)
        } else {
            footer.addArrangedSubview(footerHint(["↑", "↓"], "Select"))
        }
        let space = NSView()
        space.setContentHuggingPriority(.defaultLow, for: .horizontal)
        footer.addArrangedSubview(space)
        footer.addArrangedSubview(cycling ? footerHint(["cmd", ","], "Settings") : footerHint(["Return"], "Open"))
        footer.addArrangedSubview(footerHint(["esc"], "Close"))
    }

    private func footerHint(_ keys: [String], _ action: String) -> NSView {
        let group = NSStackView()
        group.alignment = .centerY
        group.spacing = 4
        for key in keys {
            let cap = NativeSurfaceView(fill: NativeTheme.surface, stroke: NativeTheme.rule, radius: 4)
            let label = NSTextField(labelWithString: key)
            label.font = NativeTheme.font(ofSize: 12, weight: .semibold)
            label.translatesAutoresizingMaskIntoConstraints = false
            cap.addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cap.leadingAnchor, constant: 5),
                label.trailingAnchor.constraint(equalTo: cap.trailingAnchor, constant: -5),
                label.centerYAnchor.constraint(equalTo: cap.centerYAnchor),
                cap.heightAnchor.constraint(equalToConstant: 23),
                cap.widthAnchor.constraint(greaterThanOrEqualToConstant: 23),
            ])
            group.addArrangedSubview(cap)
        }
        let label = NSTextField(labelWithString: action)
        label.font = NativeTheme.font(ofSize: 13)
        label.textColor = .secondaryLabelColor
        group.addArrangedSubview(label)
        group.setCustomSpacing(7, after: group.arrangedSubviews[keys.count - 1])
        return group
    }

    func focusSearch() {
        view.window?.makeFirstResponder(searchField)
    }

    @objc private func toggleScope() { onToggleScope?() }

    func controlTextDidChange(_ notification: Notification) {
        onQueryChanged?(searchField.stringValue)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53:
            onCancel?()
        case 36, 76:
            onCommit?()
        case 124 where !workspaceTabs.isEmpty:
            onWorkspaceOffset?(1)
        case 123 where !workspaceTabs.isEmpty:
            onWorkspaceOffset?(-1)
        case 124, 125:
            onMove?(1)
        case 123, 126:
            onMove?(-1)
        default:
            return false
        }
        return true
    }

    private func makeRow(item: WindowItem, isSelected: Bool, index: Int, isExternal: Bool) -> SwitcherRowView {
        let key = RowKey(item: item, external: isExternal, global: contextTitle == "All windows" || contextTitle == "Current app",
                         workspace: workspaceLabels[item.id], location: locationLabels[item.id]?.detail)
        let row = rowCache[key] ?? buildRow(item: item, showsWorkspace: isExternal || key.global)
        rowCache[key] = row
        row.selected = isSelected
        row.onHover = { [weak self] row in
            self?.scheduleHoverSelection(row: row, index: index)
        }
        row.onHoverExit = { [weak self] row in
            if self?.hoveredRow === row { self?.cancelHoverSelection() }
        }
        row.onClick = { [weak self] in
            self?.onSelectIndex?(index)
            self?.onCommit?()
        }
        return row
    }

    private func buildRow(item: WindowItem, showsWorkspace: Bool) -> SwitcherRowView {
        let row = SwitcherRowView()
        row.wantsLayer = true
        row.layer?.cornerRadius = 7
        row.layer?.cornerCurve = .continuous
        row.layer?.borderColor = NativeTheme.selectionBorder.cgColor
        row.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        icon.imageScaling = .scaleProportionallyUpOrDown
        if appIcons[item.processIdentifier] == nil {
            appIcons[item.processIdentifier] = NSRunningApplication(processIdentifier: item.processIdentifier)?.icon
                ?? NSImage(systemSymbolName: "square.stack.3d.up.fill", accessibilityDescription: nil)
        }
        icon.image = appIcons[item.processIdentifier]
        icon.translatesAutoresizingMaskIntoConstraints = false

        let app = NSTextField(labelWithString: item.applicationName)
        app.font = NativeTheme.font(ofSize: 13, weight: .semibold)
        app.textColor = .labelColor
        app.lineBreakMode = .byTruncatingTail
        app.maximumNumberOfLines = 1
        app.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let title = NSTextField(labelWithString: item.title)
        title.font = NativeTheme.font(ofSize: 12)
        title.textColor = .secondaryLabelColor
        title.maximumNumberOfLines = 1
        title.lineBreakMode = .byTruncatingMiddle
        title.toolTip = item.title
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let nameLine = NSStackView(views: [app])
        nameLine.orientation = .horizontal
        nameLine.alignment = .firstBaseline
        nameLine.spacing = 8
        if showsWorkspace {
            let workspace = NSTextField(labelWithString: workspaceLabels[item.id] ?? "Uncategorized")
            workspace.font = NativeTheme.font(ofSize: 11, weight: .medium)
            workspace.textColor = .secondaryLabelColor
            workspace.lineBreakMode = .byTruncatingTail
            workspace.toolTip = workspace.stringValue
            workspace.setAccessibilityLabel("Workspace: \(workspace.stringValue)")
            workspace.widthAnchor.constraint(lessThanOrEqualToConstant: 100).isActive = true
            nameLine.addArrangedSubview(workspace)
        }
        let labels = NSStackView(views: [nameLine, title])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        title.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true

        var parts: [NSView] = [icon, labels]
        labels.setContentHuggingPriority(.defaultLow, for: .horizontal)
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Reserve one consistent column in every row, including unknown locations.
        parts.append(makeLocationColumn(locationLabels[item.id]))
        let content = NSStackView(views: parts)
        content.distribution = .fill
        content.orientation = .horizontal
        content.alignment = .centerY
        content.spacing = 10
        content.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(content)

        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: Self.rowHeight),
            row.widthAnchor.constraint(equalToConstant: (panelWidth?.constant ?? 520) - 24),
            icon.widthAnchor.constraint(equalToConstant: 28),
            icon.heightAnchor.constraint(equalToConstant: 28),
            content.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 10),
            content.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -10),
            content.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            labels.widthAnchor.constraint(lessThanOrEqualToConstant: 414),
        ])
        return row
    }

    private func makeLocationColumn(_ location: WindowLocation.Label?) -> NSView {
        let column = NSView()
        column.translatesAutoresizingMaskIntoConstraints = false
        column.toolTip = location?.detail
        let desktop = NSTextField(labelWithString: location?.desktop ?? "")
        desktop.font = NativeTheme.font(ofSize: 11, weight: .medium)
        desktop.textColor = .labelColor
        let monitor = NSTextField(labelWithString: location?.monitor ?? "")
        monitor.font = NativeTheme.font(ofSize: 10)
        monitor.textColor = .secondaryLabelColor
        for label in [desktop, monitor] {
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            column.addSubview(label)
            label.leadingAnchor.constraint(equalTo: column.leadingAnchor).isActive = true
            label.trailingAnchor.constraint(equalTo: column.trailingAnchor).isActive = true
        }
        desktop.setAccessibilityLabel(location?.desktop ?? "")
        monitor.setAccessibilityLabel(location?.displayName.map { "\(location?.isExternal == true ? "External monitor" : "Built-in display"): \($0)" } ?? "")
        NSLayoutConstraint.activate([
            column.widthAnchor.constraint(equalToConstant: 128),
            column.heightAnchor.constraint(equalToConstant: 30),
            desktop.topAnchor.constraint(equalTo: column.topAnchor),
            monitor.topAnchor.constraint(equalTo: desktop.bottomAnchor, constant: 2),
        ])
        return column
    }

    private func makeExternalHeading() -> NSView {
        let separator = NSView()
        separator.translatesAutoresizingMaskIntoConstraints = false
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        let label = NSTextField(labelWithString: "Other workspaces")
        label.font = NativeTheme.font(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        separator.addSubview(line)
        separator.addSubview(label)
        NSLayoutConstraint.activate([
            separator.widthAnchor.constraint(equalToConstant: (panelWidth?.constant ?? 520) - 24),
            separator.heightAnchor.constraint(equalToConstant: 24),
            line.leadingAnchor.constraint(equalTo: separator.leadingAnchor, constant: 10),
            line.trailingAnchor.constraint(equalTo: separator.trailingAnchor, constant: -10),
            line.topAnchor.constraint(equalTo: separator.topAnchor, constant: 2),
            label.leadingAnchor.constraint(equalTo: line.leadingAnchor),
            label.bottomAnchor.constraint(equalTo: separator.bottomAnchor, constant: -1),
        ])
        return separator
    }

    func cancelHoverSelection() {
        pendingHover?.cancel()
        pendingHover = nil
        hoveredRow = nil
    }

    private func resetHoverTracking() {
        cancelHoverSelection()
        let pointer = NSEvent.mouseLocation
        hoverGate.reset(x: Double(pointer.x), y: Double(pointer.y))
    }

    private func scheduleHoverSelection(row: SwitcherRowView, index: Int) {
        guard hoverSelectionEnabled, !row.selected, hoveredRow !== row else { return }
        let pointer = NSEvent.mouseLocation
        guard hoverGate.shouldSelect(x: Double(pointer.x), y: Double(pointer.y)) else { return }
        cancelHoverSelection()
        hoveredRow = row
        pendingHover = Task { [weak self, weak row] in
            do { try await Task.sleep(for: Self.hoverSelectionDelay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.pendingHover = nil
            self.hoveredRow = nil
            guard let row, let window = row.window, window.isVisible else { return }
            let pointer = row.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            guard row.visibleRect.contains(pointer) else { return }
            self.onSelectIndex?(index)
        }
    }
}

private final class WorkspaceTabButton: NSButton {
    var selected = false
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        bezelStyle = .inline
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {
        if selected {
            NativeTheme.selection.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirtyRect)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension SwitcherViewController {
    /// Render fixture data only; never opens a panel or changes real workspaces.
    static func runLayoutChecks() {
        _ = NSApplication.shared
        let controller = SwitcherViewController()
        let panel = SwitcherPanel()
        panel.contentViewController = controller
        let fixedSize = Self.panelSize(in: NSRect(x: 0, y: 0, width: 1440, height: 900))
        controller.setPanelSize(fixedSize)
        panel.setContentSize(fixedSize)
        let path = "/Users/developer/" + String(repeating: "very-long-project-folder/", count: 100) + "index.ts"
        let windows = [
            WindowItem(id: 1, processIdentifier: -1, applicationName: "Code", title: path, lastSeenOrder: 0),
            WindowItem(id: 2, processIdentifier: -1, applicationName: "Terminal", title: "cmdamn — swift build", lastSeenOrder: 1),
            WindowItem(id: 3, processIdentifier: -1, applicationName: "Safari", title: "Project planning", lastSeenOrder: 2),
        ]
        let outside = WindowItem(id: 4, processIdentifier: -1, applicationName: "Notes", title: "Research notes", lastSeenOrder: 3)
        controller.workspaceTabs = [.init(name: "fpai", count: 3), .init(name: "Research and development with a very long workspace name", count: 1), .init(name: "Uncategorized", count: 0)]
        controller.workspaceLabels = [1: "fpai", 2: "fpai", 3: "fpai", 4: "Research"]
        controller.contextTitle = "fpai"
        var state = SwitcherState()
        state.present(windows: windows, mode: .cycling, externalWindows: [outside])
        var workspaceOffset = 0
        controller.onWorkspaceOffset = { workspaceOffset = $0 }
        let right = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124)!
        precondition(controller.handleKey(right) && workspaceOffset == 1, "Local panel arrows change workspaces")
        for (name, appearance, query) in [("unified-switcher-light", NSAppearance.Name.aqua, ""),
                                           ("unified-switcher-dark", .darkAqua, ""),
                                           ("unified-switcher-search", .aqua, "research")] {
            controller.view.appearance = NSAppearance(named: appearance)
            state.updateQuery(query)
            controller.render(state: state)
            controller.view.layoutSubtreeIfNeeded()
            precondition(controller.view.bounds.size == fixedSize, "Workspace and query changes cannot resize the switcher")
            precondition(controller.stackView.frame.height <= controller.windowArea.bounds.height + 1, "Visible rows fit the fixed window area")
            precondition(!controller.workspaceStrip.isHidden && controller.tabStack.arrangedSubviews.count == 3)
            precondition(!panel.isVisible, "Layout checks must not display desktop UI")
            if !query.isEmpty { precondition(state.selection?.id == 4 && state.selectionIsExternal, "Cross-workspace search is preserved") }
            func checkFields(_ view: NSView) {
                if let field = view as? NSTextField, field.toolTip == path {
                    let rect = field.convert(field.bounds, to: controller.view)
                    precondition(rect.maxX <= 520 && rect.minX >= 0, "Path text stays inside its row")
                }
                view.subviews.forEach(checkFields)
            }
            checkFields(controller.view)
            if let directory = ProcessInfo.processInfo.environment["CMDAMN_PREVIEW_OUTPUT_DIRECTORY"] {
                controller.view.effectiveAppearance.performAsCurrentDrawingAppearance {
                    if let bitmap = controller.view.bitmapImageRepForCachingDisplay(in: controller.view.bounds) {
                        controller.view.cacheDisplay(in: controller.view.bounds, to: bitmap)
                        let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
                        try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
                    }
                }
            }
        }
        state.present(windows: [], mode: .cycling, externalWindows: windows)
        controller.selectedWorkspaceIndex = 2
        controller.contextTitle = "Uncategorized"
        controller.render(state: state)
        precondition(!controller.emptyLabel.isHidden && controller.emptyLabel.stringValue == "No open windows in this workspace")
        let fixedFrame = panel.frame
        let footerFrame = controller.footer.convert(controller.footer.bounds, to: controller.view)
        let tabFrame = controller.workspaceStrip.convert(controller.workspaceStrip.bounds, to: controller.view)
        for count in [0, 1, 3, 14] {
            let candidates = (0..<count).map { index in
                WindowItem(id: UInt32(index + 10), processIdentifier: -1, applicationName: "Code", title: path, lastSeenOrder: index)
            }
            for query in ["", "index", "no-match-fixture"] {
                state.present(windows: candidates, mode: .cycling, externalWindows: [outside])
                state.updateQuery(query)
                controller.render(state: state)
                controller.view.layoutSubtreeIfNeeded()
                precondition(panel.frame == fixedFrame && controller.view.bounds.size == fixedSize,
                             "Empty, sparse, busy, and filtered workspaces must have identical panel frames")
                precondition(controller.footer.convert(controller.footer.bounds, to: controller.view) == footerFrame,
                             "The footer must stay anchored while workspace contents change")
                precondition(controller.workspaceStrip.convert(controller.workspaceStrip.bounds, to: controller.view) == tabFrame,
                             "Workspace tabs must stay anchored while search appears")
                precondition(controller.stackView.frame.height <= controller.windowArea.bounds.height + 1)
            }
        }
        let manyWindows = (0..<14).map { index in
            WindowItem(id: UInt32(index + 10), processIdentifier: -1, applicationName: "Code",
                       title: "Window \(index)", lastSeenOrder: index)
        }
        state.present(windows: manyWindows, mode: .cycling)
        controller.render(state: state, resetViewport: true)
        let lastVisibleIndex = controller.viewport.indices.last!
        let lastVisibleRow = controller.renderedRows[lastVisibleIndex]!
        let initialFrame = lastVisibleRow.convert(lastVisibleRow.bounds, to: controller.view)
        state.select(index: lastVisibleIndex)
        controller.renderSelection(state: state, previousIndex: 1)
        precondition(lastVisibleRow.selected && controller.renderedRows[lastVisibleIndex] === lastVisibleRow
                     && lastVisibleRow.convert(lastVisibleRow.bounds, to: controller.view) == initialFrame,
                     "Selecting a visible row must leave it beneath the pointer")
        state.moveSelection(by: 1)
        controller.renderSelection(state: state, previousIndex: lastVisibleIndex)
        precondition(controller.viewport.indices.first == 1 && controller.viewport.indices.last == state.selectedIndex,
                     "The viewport moves only far enough to reveal the next row")
        var scrolledRows = 0
        controller.onScrollRows = { scrolledRows = $0 }
        let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0)!
        controller.windowArea.scrollWheel(with: NSEvent(cgEvent: wheel)!)
        precondition(scrolledRows == 1, "A downward wheel step advances the window list by one row")

        controller.workspaceTabs = (0..<30).map { .init(name: "Workspace \($0 + 1)", count: 0) }
        controller.selectedWorkspaceIndex = 29
        controller.render(state: state)
        precondition(controller.tabStack.visibleRect.intersects(controller.tabStack.arrangedSubviews[29].frame), "Workspace tabs scroll into view")
        if ProcessInfo.processInfo.environment["CMDAMN_SWITCHER_BENCHMARK"] == "1" {
            controller.workspaceTabs = [.init(name: "fpai", count: 3), .init(name: "Research", count: 1), .init(name: "Uncategorized", count: 0)]
            let start = ProcessInfo.processInfo.systemUptime
            for index in 0..<100 {
                controller.selectedWorkspaceIndex = index % 3
                controller.contextTitle = controller.workspaceTabs[index % 3].name
                state.present(windows: Array(windows.prefix(index % 4)), mode: .cycling)
                controller.render(state: state)
            }
            let milliseconds = (ProcessInfo.processInfo.systemUptime - start) * 1000
            print(String(format: "Cached workspace rendering fixture: 100 transitions in %.1f ms (%.2f ms/transition)", milliseconds, milliseconds / 100))
        }
    }
}
