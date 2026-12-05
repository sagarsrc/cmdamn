import AppKit
import CmdamnCore

enum SwitcherPreferences {
    static let hoverSelectionKey = "switcher.hoverSelection.v1"
}

private final class SwitcherRowView: NSView {
    var selected = false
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
    var onHover: (() -> Void)?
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

    override func mouseEntered(with event: NSEvent) { onHover?() }
    override func mouseMoved(with event: NSEvent) { onHover?() }
    override func mouseDown(with event: NSEvent) { onClick?() }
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
    static let maximumVisibleRows = 7

    var onQueryChanged: ((String) -> Void)?
    var onMove: ((Int) -> Void)?
    var onSelectIndex: ((Int) -> Void)?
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
    var hoverSelectionEnabled = true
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
        stackView.spacing = 2
        stackView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.font = NativeTheme.font(ofSize: 15)
        emptyLabel.alignment = .center

        heading.font = NativeTheme.font(ofSize: 13, weight: .semibold)
        heading.textColor = .labelColor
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
        let content = NSStackView(views: [header, searchField, stackView, emptyLabel, footerArea])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        content.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        content.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(content)

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            content.topAnchor.constraint(equalTo: effectView.topAnchor),
            content.bottomAnchor.constraint(equalTo: effectView.bottomAnchor),
            searchField.heightAnchor.constraint(equalToConstant: 36),
            stackView.widthAnchor.constraint(equalToConstant: 472),
            header.widthAnchor.constraint(equalTo: stackView.widthAnchor),
            searchField.widthAnchor.constraint(equalTo: stackView.widthAnchor),
            emptyLabel.widthAnchor.constraint(equalTo: stackView.widthAnchor),
            footerArea.widthAnchor.constraint(equalTo: stackView.widthAnchor),
            separator.widthAnchor.constraint(equalTo: footerArea.widthAnchor),
            footer.widthAnchor.constraint(equalTo: footerArea.widthAnchor),
        ])
        view = effectView
    }

    func render(state: SwitcherState) {
        _ = view
        let pointer = NSEvent.mouseLocation
        hoverGate.reset(x: Double(pointer.x), y: Double(pointer.y))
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

        let maximumRows = Self.maximumVisibleRows
        let startIndex = min(max(0, state.selectedIndex - maximumRows / 2), max(0, state.visibleWindows.count - maximumRows))
        let endIndex = min(state.visibleWindows.count, startIndex + maximumRows)
        var visibleIndices = Array(startIndex..<endIndex)
        // Keep one cross-workspace result discoverable while browsing local matches.
        if let external = state.externalSectionStart, external > 0, state.selectedIndex < external {
            let localCount = min(external, maximumRows - 1)
            let localStart = min(max(0, state.selectedIndex - localCount / 2), max(0, external - localCount))
            let externalEnd = min(state.visibleWindows.count, external + maximumRows - localCount)
            visibleIndices = Array(localStart..<(localStart + localCount)) + Array(external..<externalEnd)
        }
        var addedExternalHeading = false
        for index in visibleIndices {
            let external = state.externalSectionStart.map { index >= $0 } ?? false
            if external && !addedExternalHeading {
                stackView.addArrangedSubview(makeExternalHeading())
                addedExternalHeading = true
            }
            stackView.addArrangedSubview(makeRow(item: state.visibleWindows[index], isSelected: index == state.selectedIndex, index: index, isExternal: external))
        }
        emptyLabel.isHidden = !state.visibleWindows.isEmpty
    }

    private func renderFooter(cycling: Bool) {
        footer.arrangedSubviews.forEach { footer.removeArrangedSubview($0); $0.removeFromSuperview() }
        if cycling {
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
        case 125:
            onMove?(1)
        case 126:
            onMove?(-1)
        default:
            return false
        }
        return true
    }

    private func makeRow(item: WindowItem, isSelected: Bool, index: Int, isExternal: Bool) -> NSView {
        let row = SwitcherRowView()
        row.selected = isSelected
        row.onHover = { [weak self] in
            self?.selectFromHover(index: index)
        }
        row.onClick = { [weak self] in
            self?.onSelectIndex?(index)
            self?.onCommit?()
        }
        row.wantsLayer = true
        row.layer?.cornerRadius = 7
        row.layer?.cornerCurve = .continuous
        row.layer?.backgroundColor = isSelected
            ? NativeTheme.selection.cgColor
            : NSColor.clear.cgColor
        row.layer?.borderWidth = isSelected ? 1 : 0
        row.layer?.borderColor = NativeTheme.selectionBorder.cgColor
        row.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.image = NSRunningApplication(processIdentifier: pid_t(item.processIdentifier))?.icon
            ?? NSImage(systemSymbolName: "square.stack.3d.up.fill", accessibilityDescription: nil)
        icon.translatesAutoresizingMaskIntoConstraints = false

        let app = NSTextField(labelWithString: item.applicationName)
        app.font = NativeTheme.font(ofSize: 13, weight: .semibold)
        app.textColor = .labelColor
        app.lineBreakMode = .byTruncatingTail

        let title = NSTextField(labelWithString: item.title)
        title.font = NativeTheme.font(ofSize: 12)
        title.textColor = .secondaryLabelColor
        title.lineBreakMode = .byTruncatingTail

        let nameLine = NSStackView(views: [app])
        nameLine.orientation = .horizontal
        nameLine.alignment = .firstBaseline
        nameLine.spacing = 8
        if isExternal || contextTitle == "All windows" || contextTitle == "Current app" {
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
            row.heightAnchor.constraint(equalToConstant: 46),
            row.widthAnchor.constraint(equalToConstant: 472),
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
            separator.widthAnchor.constraint(equalToConstant: 472),
            separator.heightAnchor.constraint(equalToConstant: 24),
            line.leadingAnchor.constraint(equalTo: separator.leadingAnchor, constant: 10),
            line.trailingAnchor.constraint(equalTo: separator.trailingAnchor, constant: -10),
            line.topAnchor.constraint(equalTo: separator.topAnchor, constant: 2),
            label.leadingAnchor.constraint(equalTo: line.leadingAnchor),
            label.bottomAnchor.constraint(equalTo: separator.bottomAnchor, constant: -1),
        ])
        return separator
    }

    private func selectFromHover(index: Int) {
        guard hoverSelectionEnabled else { return }
        let pointer = NSEvent.mouseLocation
        guard hoverGate.shouldSelect(x: Double(pointer.x), y: Double(pointer.y)) else { return }
        onSelectIndex?(index)
    }
}
