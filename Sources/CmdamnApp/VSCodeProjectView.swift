import AppKit

/// Compact project launcher for a named workspace. Selecting a location saves
/// launch metadata only; window membership remains an explicit user action.
@MainActor
final class VSCodeProjectView: NativeSurfaceStackView {
    var onChange: (() -> Void)?
    private let store: WorkspaceStore
    private let workspaceID: UUID
    private let feedback = NSTextField(wrappingLabelWithString: "")
    private var remotePrompt: RemoteVSCodeProjectPrompt?
    private var isChoosingFolder = false
    private var isLaunching = false

    init(store: WorkspaceStore, workspaceID: UUID) {
        self.store = store
        self.workspaceID = workspaceID
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        feedback.font = NativeTheme.font(ofSize: 13)
        refresh()
    }
    required init?(coder: NSCoder) { nil }

    private var project: VSCodeProject? { store.groups.first(where: { $0.id == workspaceID })?.vscodeProject }

    func refresh() {
        arrangedSubviews.forEach { removeArrangedSubview($0); $0.removeFromSuperview() }
        let title = NSTextField(labelWithString: project.map { "VS Code · \($0.displayName)" } ?? "VS Code project")
        title.font = NativeTheme.font(ofSize: 14, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.toolTip = title.stringValue
        let summary = NSTextField(labelWithString: project?.locationSummary ?? "Choose a folder to open for this workspace.")
        summary.font = NativeTheme.font(ofSize: 13)
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingMiddle
        summary.maximumNumberOfLines = 1
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        summary.toolTip = project?.locationSummary
        let text = NSStackView(views: [title, summary])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 3
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        var views: [NSView] = [text, spacer]
        if project != nil {
            let open = NSButton(title: isLaunching ? "Opening…" : "Open in VS Code", target: self, action: #selector(openProject))
            NativeTheme.styleButton(open)
            open.isEnabled = !isLaunching
            open.widthAnchor.constraint(equalToConstant: 140).isActive = true
            views.append(open)
        }
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 12
        addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: widthAnchor, constant: -24).isActive = true
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
        summary.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
        let local = NSButton(title: project == nil ? "Choose folder…" : "Change folder…", target: self, action: #selector(chooseFolder))
        let remote = NSButton(title: "Remote SSH…", target: self, action: #selector(chooseRemoteFolder))
        [local, remote].forEach { NativeTheme.styleButton($0) }
        var actions: [NSView] = [local, remote]
        if project != nil {
            let remove = NSButton(title: "Remove location", target: self, action: #selector(removeProject))
            NativeTheme.styleButton(remove)
            actions.append(remove)
        }
        let buttons = NSStackView(views: actions)
        buttons.spacing = 8
        addArrangedSubview(buttons)
        if !feedback.stringValue.isEmpty {
            addArrangedSubview(feedback)
            feedback.widthAnchor.constraint(equalTo: widthAnchor, constant: -24).isActive = true
        }
    }

    @objc private func chooseFolder() {
        guard !isChoosingFolder, remotePrompt == nil, let window else { return }
        isChoosingFolder = true
        let panel = NSOpenPanel()
        panel.title = "Choose VS Code project folder"
        panel.message = "This saves a project location for this workspace. It does not assign other VS Code windows."
        panel.prompt = "Choose folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        if let project, project.kind == .localFolder { panel.directoryURL = URL(fileURLWithPath: project.path) }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.isChoosingFolder = false
            guard response == .OK, let folder = panel.url else { return }
            do { self.save(try VSCodeProject(kind: .localFolder, path: folder.path)) }
            catch { self.showMessage(error.localizedDescription, isError: true) }
        }
    }

    @objc private func chooseRemoteFolder() {
        guard !isChoosingFolder, remotePrompt == nil, let window else { return }
        let prompt = RemoteVSCodeProjectPrompt(project: project)
        remotePrompt = prompt
        prompt.present(in: window) { [weak self] project in
            guard let self else { return }
            self.remotePrompt = nil
            if let project { self.save(project) }
        }
    }

    @objc private func removeProject() { save(nil) }

    private func save(_ project: VSCodeProject?) {
        guard store.setVSCodeProject(project, for: workspaceID) else {
            showMessage("This workspace is no longer available.", isError: true)
            return
        }
        feedback.stringValue = ""
        refresh()
        onChange?()
    }

    @objc private func openProject() {
        guard !isLaunching, let project else { return }
        isLaunching = true
        feedback.stringValue = ""
        refresh()
        VSCodeProjectLauncher.open(project) { [weak self] result in
            guard let self else { return }
            self.isLaunching = false
            switch result {
            case .success:
                self.showMessage("Sent this project to VS Code. Use Move on its window to add it to this workspace.", isError: false)
            case .failure(let error): self.showMessage(error.localizedDescription, isError: true)
            }
        }
    }

    private func showMessage(_ text: String, isError: Bool) {
        feedback.stringValue = text
        feedback.textColor = isError ? .systemRed : .secondaryLabelColor
        refresh()
    }
}

@MainActor
private final class RemoteVSCodeProjectPrompt: NSObject, NSTextFieldDelegate {
    private let alert = NSAlert()
    private let host = NSTextField()
    private let path = NSTextField()
    private let validation = NSTextField(wrappingLabelWithString: "")

    init(project: VSCodeProject?) {
        super.init()
        alert.messageText = "Remote SSH project folder"
        alert.informativeText = "Use an existing SSH host alias and an absolute remote path. VS Code Remote - SSH handles the connection and authentication."
        alert.addButton(withTitle: "Save location")
        alert.addButton(withTitle: "Cancel")
        host.placeholderString = "e.g. contabo"
        path.placeholderString = "/srv/project"
        if let project, project.kind == .remoteSSH { host.stringValue = project.sshHost ?? ""; path.stringValue = project.path }
        host.delegate = self
        path.delegate = self
        host.setAccessibilityLabel("SSH host alias")
        path.setAccessibilityLabel("Absolute remote project path")
        let hostLabel = NSTextField(labelWithString: "SSH host alias")
        let pathLabel = NSTextField(labelWithString: "Remote folder")
        [hostLabel, pathLabel].forEach { $0.font = NativeTheme.font(ofSize: 12, weight: .medium) }
        validation.font = NativeTheme.font(ofSize: 13)
        let accessory = NSStackView(views: [hostLabel, host, pathLabel, path, validation])
        accessory.orientation = .vertical
        accessory.alignment = .leading
        accessory.spacing = 7
        accessory.frame = NSRect(x: 0, y: 0, width: 360, height: 155)
        for view in [hostLabel, host, pathLabel, path, validation] { view.widthAnchor.constraint(equalToConstant: 360).isActive = true }
        alert.accessoryView = accessory
        validate()
    }

    func present(in window: NSWindow, completion: @escaping (VSCodeProject?) -> Void) {
        alert.beginSheetModal(for: window) { [self] response in
            let project = response == .alertFirstButtonReturn ? try? VSCodeProject(kind: .remoteSSH, path: path.stringValue, sshHost: host.stringValue) : nil
            completion(project)
        }
        alert.window.makeFirstResponder(host)
    }
    func controlTextDidChange(_ notification: Notification) { validate() }
    private func validate() {
        do {
            _ = try VSCodeProject(kind: .remoteSSH, path: path.stringValue, sshHost: host.stringValue)
            alert.buttons[0].isEnabled = true
            validation.stringValue = "Ready to save this remote project location."
            validation.textColor = .secondaryLabelColor
        } catch {
            alert.buttons[0].isEnabled = false
            validation.stringValue = error.localizedDescription
            validation.textColor = .secondaryLabelColor
        }
    }
}
