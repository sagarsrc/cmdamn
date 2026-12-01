import Foundation

extension VSCodeProject {
    /// Pure argument/encoding checks. No VS Code process or SSH connection runs.
    static func runChecks() {
        let localPath = "/tmp/project with spaces;$(echo literal)"
        let local = try! VSCodeProject(kind: .localFolder, path: localPath)
        precondition(try! local.launchArguments() == ["--new-window", localPath], "Local paths must remain one literal argument")
        let remote = try! VSCodeProject(kind: .remoteSSH, path: "/srv/project with spaces/#notes?draft%1", sshHost: "contabo")
        let args = try! remote.launchArguments()
        precondition(args.count == 3 && args[0] == "--new-window" && args[1] == "--folder-uri")
        let uri = URLComponents(string: args[2])!
        precondition(uri.scheme == "vscode-remote" && uri.host == "ssh-remote+contabo")
        precondition(uri.path == remote.path && uri.query == nil && uri.fragment == nil, "Remote path punctuation must be percent-encoded")
        precondition(remote.displayName == "#notes?draft%1" && remote.locationSummary.contains("contabo"))
        precondition((try? VSCodeProject(kind: .localFolder, path: "relative/path")) == nil)
        precondition((try? VSCodeProject(kind: .remoteSSH, path: "/srv/project", sshHost: "bad host;command")) == nil)
        precondition((try? VSCodeProject(kind: .remoteSSH, path: "/srv/project\ncommand", sshHost: "contabo")) == nil)
        let encoded = try! JSONEncoder().encode(remote)
        precondition(try! JSONDecoder().decode(VSCodeProject.self, from: encoded) == remote)
        let invalidJSON = Data("{\"kind\":\"localFolder\",\"path\":\"relative\"}".utf8)
        precondition((try? JSONDecoder().decode(VSCodeProject.self, from: invalidJSON)) == nil, "Decoded project paths must receive the same validation")
    }
}
