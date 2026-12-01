import AppKit

/// The hub and Settings share the same destinations and sidebar geometry.
@MainActor
final class WorkspaceNavigationView: NSView {
    enum Destination: CaseIterable {
        case windows, savedLayouts, general, shortcuts
        var title: String {
            switch self {
            case .windows: "Windows"
            case .savedLayouts: "Saved layouts"
            case .general: "General"
            case .shortcuts: "Shortcuts"
            }
        }
        var symbol: String {
            switch self {
            case .windows: "macwindow.on.rectangle"
            case .savedLayouts: "square.stack"
            case .general: "gearshape"
            case .shortcuts: "keyboard"
            }
        }
        var section: WorkspaceManager.Section? {
            switch self {
            case .windows: nil
            case .savedLayouts: .savedLayouts
            case .general: .general
            case .shortcuts: .shortcuts
            }
        }
        static func settings(_ section: WorkspaceManager.Section) -> Self {
            switch section {
            case .general: .general
            case .shortcuts: .shortcuts
            case .savedLayouts: .savedLayouts
            }
        }
    }
    static let width: CGFloat = 204
    var onSelect: ((Destination) -> Void)?
    var selected: Destination = .windows { didSet { selectCurrentDestination() } }
    private final class Item: NSObject {
        let title: String
        let destination: Destination?
        let children: [Item]
        init(_ title: String, destination: Destination? = nil, children: [Item] = []) {
            self.title = title; self.destination = destination; self.children = children
        }
    }
    private let groups = [
        Item("Workspace", children: [Item("Windows", destination: .windows), Item("Saved layouts", destination: .savedLayouts)]),
        Item("Settings", children: [Item("General", destination: .general), Item("Shortcuts", destination: .shortcuts)]),
    ]
    private let outline = NSOutlineView()
    private var synchronizing = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let material = NSVisualEffectView()
        material.material = .sidebar
        material.blendingMode = .withinWindow
        material.state = .active
        material.translatesAutoresizingMaskIntoConstraints = false
        addSubview(material)
        let title = NSTextField(labelWithString: "Cmdamn")
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.translatesAutoresizingMaskIntoConstraints = false
        addSubview(title)
        let logo = NSImageView(image: CmdamnBrand.image)
        logo.imageScaling = .scaleProportionallyDown
        logo.translatesAutoresizingMaskIntoConstraints = false
        logo.setAccessibilityLabel("Cmdamn logo")
        addSubview(logo)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("navigation"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.backgroundColor = .clear
        outline.intercellSpacing = NSSize(width: 0, height: 3)
        outline.indentationPerLevel = 0
        outline.allowsEmptySelection = false
        outline.allowsMultipleSelection = false
        outline.focusRingType = .default
        outline.dataSource = self
        outline.delegate = self
        outline.setAccessibilityLabel("Cmdamn navigation")
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = outline
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(divider)
        NSLayoutConstraint.activate([
            material.leadingAnchor.constraint(equalTo: leadingAnchor),
            material.trailingAnchor.constraint(equalTo: trailingAnchor),
            material.topAnchor.constraint(equalTo: topAnchor),
            material.bottomAnchor.constraint(equalTo: bottomAnchor),
            logo.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            logo.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            logo.widthAnchor.constraint(equalToConstant: 28),
            logo.heightAnchor.constraint(equalToConstant: 28),
            title.leadingAnchor.constraint(equalTo: logo.trailingAnchor, constant: 8),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 24),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            divider.topAnchor.constraint(equalTo: topAnchor),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
        ])
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        selectCurrentDestination()
    }
    required init?(coder: NSCoder) { nil }

    private func selectCurrentDestination() {
        guard let item = groups.flatMap(\.children).first(where: { $0.destination == selected }) else { return }
        synchronizing = true
        defer { synchronizing = false }
        if let parent = groups.first(where: { $0.children.contains(item) }) { outline.expandItem(parent) }
        let row = outline.row(forItem: item)
        guard row >= 0 else { return }
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }
}

extension WorkspaceNavigationView: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Item)?.children.count ?? groups.count
    }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? Item)?.children ?? groups)[index]
    }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !(item as! Item).children.isEmpty
    }
    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        (item as! Item).destination == nil
    }
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        (item as! Item).destination != nil
    }
    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        (item as! Item).destination == nil ? 28 : 36
    }
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let item = item as! Item
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: item.title)
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        if let destination = item.destination {
            label.font = .systemFont(ofSize: 14)
            label.lineBreakMode = .byTruncatingTail
            let image = NSImageView(image: NSImage(systemSymbolName: destination.symbol, accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: 16, weight: .regular))!)
            image.translatesAutoresizingMaskIntoConstraints = false
            image.imageScaling = .scaleProportionallyDown
            image.contentTintColor = .secondaryLabelColor
            cell.addSubview(image)
            cell.imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                image.widthAnchor.constraint(equalToConstant: 20),
                image.heightAnchor.constraint(equalToConstant: 20),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 34),
            ])
        } else {
            label.font = .systemFont(ofSize: 12, weight: .semibold)
            label.textColor = .secondaryLabelColor
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4).isActive = true
        }
        NSLayoutConstraint.activate([
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !synchronizing, let item = outline.item(atRow: outline.selectedRow) as? Item,
              let destination = item.destination, destination != selected else { return }
        onSelect?(destination)
    }
}
