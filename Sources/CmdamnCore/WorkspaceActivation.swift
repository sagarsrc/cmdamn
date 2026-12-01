public enum WorkspaceActivation {
    /// Returns the order in which workspace windows should be raised. The
    /// preferred (last-focused) window is always last so it remains frontmost.
    public static func sequence(windows: [WindowItem], preferredID: UInt32?) -> [WindowItem] {
        guard !windows.isEmpty else { return [] }
        let preferred = preferredID.flatMap { id in windows.first(where: { $0.id == id }) }
            ?? windows.min(by: { $0.lastSeenOrder < $1.lastSeenOrder })!
        return windows.filter { $0.id != preferred.id } + [preferred]
    }
}
