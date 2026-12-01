import Foundation

public struct SwitcherState: Equatable, Sendable {
    public enum CycleDirection: Equatable, Sendable {
        case forward
        case backward
    }

    public enum Mode: Equatable, Sendable {
        case cycling
        case searching
    }

    public private(set) var allWindows: [WindowItem] = []
    public private(set) var visibleWindows: [WindowItem] = []
    public private(set) var selectedIndex = 0
    public private(set) var query = ""
    public private(set) var mode: Mode = .cycling
    /// Index of the first outside-workspace result, including zero when there
    /// are no local matches. Nil means there is no external result section.
    public private(set) var externalSectionStart: Int?
    private var externalWindows: [WindowItem] = []

    public var selection: WindowItem? {
        visibleWindows.indices.contains(selectedIndex) ? visibleWindows[selectedIndex] : nil
    }

    public var selectionIsExternal: Bool {
        selection != nil && externalSectionStart.map { selectedIndex >= $0 } == true
    }

    public init() {}

    public mutating func present(
        windows: [WindowItem],
        mode: Mode,
        cycleDirection: CycleDirection = .forward,
        externalWindows: [WindowItem] = []
    ) {
        var seen: Set<WindowIdentity> = []
        allWindows = windows.filter { seen.insert(WindowIdentity($0)).inserted }
        // Local ownership wins when the catalog contains a duplicate candidate.
        self.externalWindows = externalWindows.filter { seen.insert(WindowIdentity($0)).inserted }
        self.mode = mode
        query = ""
        externalSectionStart = nil
        visibleWindows = allWindows
        guard mode == .cycling, !allWindows.isEmpty else {
            selectedIndex = 0
            return
        }
        switch cycleDirection {
        case .forward:
            selectedIndex = allWindows.count > 1 ? 1 : 0
        case .backward:
            selectedIndex = allWindows.count - 1
        }
    }

    public mutating func moveSelection(by offset: Int) {
        guard !visibleWindows.isEmpty else { return }
        selectedIndex = (selectedIndex + offset).modulo(visibleWindows.count)
    }

    public mutating func select(index: Int) {
        guard visibleWindows.indices.contains(index) else { return }
        selectedIndex = index
    }

    public mutating func updateQuery(_ newQuery: String) {
        query = newQuery
        let searchQuery = newQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !searchQuery.isEmpty else {
            visibleWindows = allWindows
            externalSectionStart = nil
            selectedIndex = 0
            return
        }

        let localMatches = Self.rankedMatches(in: allWindows, query: searchQuery)
        let externalMatches = Self.rankedMatches(in: externalWindows, query: searchQuery)
        externalSectionStart = externalMatches.isEmpty ? nil : localMatches.count
        visibleWindows = localMatches + externalMatches
        selectedIndex = 0
    }

    private static func rankedMatches(in windows: [WindowItem], query: String) -> [WindowItem] {
        windows.enumerated().compactMap { index, window -> (window: WindowItem, score: Int, index: Int)? in
            let appScore = FuzzyMatcher.score(query: query, candidate: window.applicationName)
            let titleScore = FuzzyMatcher.score(query: query, candidate: window.title)
            let combinedScore = FuzzyMatcher.score(query: query, candidate: window.applicationName + " " + window.title).map { $0 - 4 }
            guard let best = [appScore, titleScore, combinedScore].compactMap({ $0 }).max() else { return nil }
            return (window, best, index)
        }
        .sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.window.lastSeenOrder != $1.window.lastSeenOrder { return $0.window.lastSeenOrder < $1.window.lastSeenOrder }
            return $0.index < $1.index
        }
        .map(\.window)
    }
}

private struct WindowIdentity: Hashable, Sendable {
    let runtimeID: UInt32
    let processIdentifier: Int32

    init(_ window: WindowItem) {
        runtimeID = window.id
        processIdentifier = window.processIdentifier
    }
}

private extension Int {
    func modulo(_ divisor: Int) -> Int {
        let remainder = self % divisor
        return remainder >= 0 ? remainder : remainder + divisor
    }
}
