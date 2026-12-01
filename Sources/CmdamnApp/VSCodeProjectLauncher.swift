import AppKit

/// Uses VS Code's bundled CLI directly, so no Terminal or shell command assembly
/// is required. Remote connection/authentication remains VS Code's own flow.
enum VSCodeProjectLauncher {
    @MainActor
    static func open(_ project: VSCodeProject,
                     completion: @escaping @MainActor @Sendable (Result<Void, VSCodeProjectError>) -> Void) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") else {
            completion(.failure(.missingVSCode)); return
        }
        let executable = app.appendingPathComponent("Contents/Resources/app/bin/code")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            completion(.failure(.missingLauncher)); return
        }
        if project.kind == .localFolder {
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: project.path, isDirectory: &directory), directory.boolValue else {
                completion(.failure(.missingLocalFolder(project.path))); return
            }
        }
        let arguments: [String]
        do { arguments = try project.launchArguments() }
        catch { completion(.failure(.launchFailed(error.localizedDescription))); return }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            let result: Result<Void, VSCodeProjectError> = process.terminationStatus == 0
                ? .success(()) : .failure(.launchFailed("The launcher exited with status \(process.terminationStatus)."))
            Task { @MainActor in completion(result) }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            do { try process.run() }
            catch {
                let result: Result<Void, VSCodeProjectError> = .failure(.launchFailed(error.localizedDescription))
                Task { @MainActor in completion(result) }
            }
        }
    }
}
