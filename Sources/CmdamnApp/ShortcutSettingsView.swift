import AppKit

@MainActor
final class ShortcutSettingsView: NSStackView {
    private var recorders: [ShortcutCommand: NSButton] = [:]
    private var clearButtons: [ShortcutCommand: NSButton] = [:]
    private var capsules: [ShortcutCommand: NativeSurfaceView] = [:]
    private let feedback = NSTextField(wrappingLabelWithString: "Click a shortcut to record a new combination. Escape cancels.")
    private var recording: ShortcutCommand?
    private var eventMonitor: Any?
    private var flagsMonitor: Any?
    private var recordingGesture = WorkspaceMoveGesture()
    private var rightDown = false
    private var rightOptionDown = false
    private var closeObserver: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 18
        addGroup("Workspaces", commands: [.overview, .cycleWorkspaces, .switchWorkspace, .moveWindow])
        addGroup("Windows", commands: [.cycleWindows, .cycleUncategorized, .search])
        feedback.font = .systemFont(ofSize: 13)
        feedback.textColor = .secondaryLabelColor
        addArrangedSubview(feedback)
        feedback.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        let reset = NSButton(title: "Restore Defaults", target: self, action: #selector(resetShortcuts))
        reset.controlSize = .small
        addArrangedSubview(reset)
        refreshRecorders()
    }
    required init?(coder: NSCoder) { nil }

    private func addGroup(_ title: String, commands: [ShortcutCommand]) {
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        addArrangedSubview(heading)
        setCustomSpacing(8, after: heading)
        let group = NativeSurfaceView(fill: NativeTheme.surface, radius: 12)
        group.translatesAutoresizingMaskIntoConstraints = false
        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 0
        rows.translatesAutoresizingMaskIntoConstraints = false
        group.addSubview(rows)
        for (index, command) in commands.enumerated() {
            if index > 0 {
                let separator = NSBox()
                separator.boxType = .separator
                rows.addArrangedSubview(separator)
                separator.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            }
            let row = makeRow(command)
            rows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        }
        addArrangedSubview(group)
        NSLayoutConstraint.activate([
            group.widthAnchor.constraint(equalTo: widthAnchor),
            rows.leadingAnchor.constraint(equalTo: group.leadingAnchor, constant: 16),
            rows.trailingAnchor.constraint(equalTo: group.trailingAnchor, constant: -16),
            rows.topAnchor.constraint(equalTo: group.topAnchor, constant: 2),
            rows.bottomAnchor.constraint(equalTo: group.bottomAnchor, constant: -2),
        ])
    }

    private func makeRow(_ command: ShortcutCommand) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: command.title)
        title.font = .systemFont(ofSize: 14, weight: .medium)
        let help = NSTextField(wrappingLabelWithString: command.help)
        help.font = .systemFont(ofSize: 13)
        help.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [title, help])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 3
        labels.translatesAutoresizingMaskIntoConstraints = false
        let capsule = NativeSurfaceView(fill: .textBackgroundColor, stroke: NativeTheme.rule, radius: 15)
        capsule.translatesAutoresizingMaskIntoConstraints = false
        let record = NSButton(title: "", target: self, action: #selector(recordShortcut(_:)))
        record.isBordered = false
        record.font = .systemFont(ofSize: 14, weight: .medium)
        record.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
        record.translatesAutoresizingMaskIntoConstraints = false
        let clear = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear shortcut")!, target: self, action: #selector(disableShortcut(_:)))
        clear.isBordered = false
        clear.contentTintColor = .tertiaryLabelColor
        clear.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
        clear.setAccessibilityLabel("Clear \(command.title.lowercased()) shortcut")
        clear.toolTip = "Clear shortcut"
        clear.translatesAutoresizingMaskIntoConstraints = false
        capsule.addSubview(record)
        capsule.addSubview(clear)
        row.addSubview(labels)
        row.addSubview(capsule)
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 66),
            labels.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            labels.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            labels.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor, constant: 12),
            labels.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor, constant: -12),
            labels.trailingAnchor.constraint(equalTo: capsule.leadingAnchor, constant: -20),
            title.widthAnchor.constraint(equalTo: labels.widthAnchor),
            help.widthAnchor.constraint(equalTo: labels.widthAnchor),
            capsule.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            capsule.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            capsule.widthAnchor.constraint(equalToConstant: 200),
            capsule.heightAnchor.constraint(equalToConstant: 30),
            record.leadingAnchor.constraint(equalTo: capsule.leadingAnchor, constant: 10),
            record.trailingAnchor.constraint(equalTo: capsule.trailingAnchor, constant: -30),
            record.topAnchor.constraint(equalTo: capsule.topAnchor),
            record.bottomAnchor.constraint(equalTo: capsule.bottomAnchor),
            clear.trailingAnchor.constraint(equalTo: capsule.trailingAnchor, constant: -7),
            clear.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
            clear.widthAnchor.constraint(equalToConstant: 18),
            clear.heightAnchor.constraint(equalToConstant: 18),
        ])
        recorders[command] = record
        clearButtons[command] = clear
        capsules[command] = capsule
        return row
    }

    private func refreshRecorders() {
        for command in ShortcutCommand.allCases {
            let binding = ShortcutPreferences.shared.binding(command)
            let isRecording = recording == command
            let display = isRecording ? "Type shortcut…" : binding.enabled ? binding.symbolTitle : "Record Shortcut"
            recorders[command]?.title = display
            recorders[command]?.contentTintColor = binding.enabled || isRecording ? .labelColor : .secondaryLabelColor
            recorders[command]?.setAccessibilityLabel(isRecording ? "Recording \(command.title)" : "\(command.title): \(binding.title). Click to record.")
            recorders[command]?.toolTip = binding.title
            clearButtons[command]?.isHidden = !binding.enabled || isRecording
            capsules[command]?.stroke = isRecording ? NativeTheme.accent : NativeTheme.rule
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { stopRecording() }
        super.viewWillMove(toWindow: newWindow)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        if let window {
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopRecording() }
            }
        }
    }

    @objc private func disableShortcut(_ button: NSButton) {
        guard let command = ShortcutCommand(rawValue: button.identifier?.rawValue ?? "") else { return }
        stopRecording()
        var binding = ShortcutPreferences.shared.binding(command)
        binding.enabled = false
        save(binding, command: command)
    }
    @objc private func recordShortcut(_ button: NSButton) {
        stopRecording()
        guard let command = ShortcutCommand(rawValue: button.identifier?.rawValue ?? "") else { return }
        recording = command
        ShortcutPreferences.shared.isRecording = true
        recordingGesture.reset()
        rightDown = false
        rightOptionDown = false
        feedback.textColor = .secondaryLabelColor
        feedback.stringValue = command == .moveWindow
            ? "Double-tap and release Right Cmd, or press a modifier shortcut. Escape cancels."
            : "Press a shortcut for \(command.title.lowercased()). Escape cancels."
        refreshRecorders()
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self else { return event }
            if self.recording == .moveWindow,
               self.recordingGesture.process(type: .flagsChanged, code: Int64(event.keyCode),
                   flags: CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue)), time: event.timestamp) == .armed {
                self.stopRecording()
                self.save(ShortcutCommand.moveWindow.defaultBinding, command: .moveWindow)
                return event
            }
            if event.keyCode == 54 { self.rightDown = event.modifierFlags.contains(.command) ? !self.rightDown : false }
            if !event.modifierFlags.contains(.command) { self.rightDown = false }
            if event.keyCode == 61 { self.rightOptionDown = event.modifierFlags.contains(.option) ? !self.rightOptionDown : false }
            if !event.modifierFlags.contains(.option) { self.rightOptionDown = false }
            return event
        }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let command = self.recording else { return event }
            if event.keyCode == 53 {
                self.stopRecording()
                self.feedback.stringValue = "Recording canceled."
                return nil
            }
            let modifiers = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue)).intersection(ShortcutBinding.modifierMask)
            let binding = ShortcutBinding(keyCode: Int64(event.keyCode), modifiers: modifiers.rawValue, rightCommand: self.rightDown, rightOption: self.rightOptionDown)
            self.stopRecording()
            self.save(binding, command: command)
            return nil
        }
    }
    private func stopRecording() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        flagsMonitor = nil
        recording = nil
        recordingGesture.reset()
        ShortcutPreferences.shared.isRecording = false
        refreshRecorders()
    }
    private func save(_ binding: ShortcutBinding, command: ShortcutCommand) {
        if let error = ShortcutPreferences.shared.set(binding, for: command) {
            feedback.textColor = .systemRed
            feedback.stringValue = error
            return
        }
        refreshRecorders()
        feedback.textColor = .secondaryLabelColor
        feedback.stringValue = binding.enabled ? "Saved \(command.title.lowercased()): \(binding.title)." : "\(command.title) shortcut cleared."
    }
    @objc private func resetShortcuts() {
        stopRecording()
        ShortcutPreferences.shared.reset()
        refreshRecorders()
        feedback.textColor = .secondaryLabelColor
        feedback.stringValue = "Default shortcuts restored."
    }
}
