import AppKit
import UniformTypeIdentifiers

/// Native file dialogs keep portable preferences separate from window management.
@MainActor
final class PreferencesFileController {
    var onImported: (() -> Void)?
    var onResult: ((String) -> Void)?
    private let service: PreferencesConfigurationService
    private var isPresenting = false

    init(store: WorkspaceStore) {
        service = PreferencesConfigurationService(store: store)
    }

    func exportPreferences(in window: NSWindow) {
        guard !isPresenting, window.attachedSheet == nil else { return }
        isPresenting = true
        let panel = NSSavePanel()
        panel.title = "Export Cmdamn preferences"
        panel.nameFieldStringValue = "cmdamn-preferences.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.isPresenting = false
            guard response == .OK, let url = panel.url else { return }
            do {
                try self.service.exportData().write(to: url, options: .atomic)
                self.onResult?("Exported preferences to \(url.lastPathComponent).")
            } catch { self.showError(error, in: window) }
        }
    }

    func importPreferences(in window: NSWindow) {
        guard !isPresenting, window.attachedSheet == nil else { return }
        isPresenting = true
        let panel = NSOpenPanel()
        panel.title = "Import Cmdamn preferences"
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            guard response == .OK, let url = panel.url else { self.isPresenting = false; return }
            do {
                let prepared = try self.service.previewImport(Data(contentsOf: url))
                let confirm = NSAlert()
                confirm.messageText = "Import preferences?"
                confirm.informativeText = prepared.summary
                confirm.addButton(withTitle: "Cancel")
                let action = confirm.addButton(withTitle: "Import preferences")
                action.keyEquivalent = ""
                confirm.beginSheetModal(for: window) { [weak self] answer in
                    guard let self else { return }
                    self.isPresenting = false
                    guard answer == .alertSecondButtonReturn else { return }
                    do {
                        try self.service.applyImport(prepared)
                        self.onImported?()
                        self.onResult?("Imported preferences.")
                    } catch { self.showError(error, in: window) }
                }
            } catch {
                self.isPresenting = false
                self.showError(error, in: window)
            }
        }
    }

    private func showError(_ error: Error, in window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = "Could not use these preferences"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window)
    }
}
