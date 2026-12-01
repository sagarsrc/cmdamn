import Foundation

/// A project launch location, independent of window membership. Opening it never
/// creates a rule that captures other VS Code windows.
struct VSCodeProject: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case localFolder, remoteSSH }
    let kind: Kind
    let path: String
    let sshHost: String?

    init(kind: Kind, path: String, sshHost: String? = nil) throws {
        guard path.hasPrefix("/"), path.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw VSCodeProjectError.invalidPath
        }
        let host = sshHost?.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .remoteSSH {
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
            guard let host, !host.isEmpty, host.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
                throw VSCodeProjectError.invalidSSHHost
            }
        }
        self.kind = kind
        self.path = path
        self.sshHost = kind == .remoteSSH ? host : nil
    }

    enum CodingKeys: String, CodingKey { case kind, path, sshHost }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(kind: values.decode(Kind.self, forKey: .kind),
            path: values.decode(String.self, forKey: .path),
            sshHost: values.decodeIfPresent(String.self, forKey: .sshHost))
    }

    var displayName: String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        return name.isEmpty ? path : name
    }
    var locationSummary: String {
        kind == .localFolder ? path : "SSH \(sshHost ?? "") · \(path)"
    }

    /// Arguments are passed directly to Process. A path containing shell syntax
    /// remains a single literal argument and cannot execute a command.
    func launchArguments() throws -> [String] {
        if kind == .localFolder { return ["--new-window", path] }
        guard let sshHost else { throw VSCodeProjectError.invalidSSHHost }
        var location = URLComponents()
        location.scheme = "vscode-remote"
        location.host = "ssh-remote+\(sshHost)"
        location.path = path
        guard let uri = location.url?.absoluteString else { throw VSCodeProjectError.invalidPath }
        return ["--new-window", "--folder-uri", uri]
    }
}

enum VSCodeProjectError: LocalizedError, Sendable {
    case invalidPath
    case invalidSSHHost
    case missingVSCode
    case missingLocalFolder(String)
    case missingLauncher
    case launchFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPath: "Enter an absolute folder path beginning with /. Line breaks and control characters are not supported."
        case .invalidSSHHost: "Enter an SSH configuration alias using letters, numbers, dots, underscores, or hyphens, such as contabo."
        case .missingVSCode: "Visual Studio Code is not installed or could not be found. Install VS Code, then try again."
        case .missingLocalFolder(let path): "The local folder does not exist: \(path). Choose its current location."
        case .missingLauncher: "The installed VS Code app does not contain its command-line launcher. Reinstall VS Code, then try again."
        case .launchFailed(let message): "VS Code could not open this project. \(message)"
        }
    }
}
