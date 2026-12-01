import CmdamnCore

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError("Core check failed: \(message)") }
}

check(FuzzyMatcher.score(query: "resume", candidate: "Résumé Editor") != nil, "diacritic matching")
check(FuzzyMatcher.score(query: "xyz", candidate: "Safari") == nil, "negative matching")
check(
    FuzzyMatcher.score(query: "term", candidate: "Terminal")!
        > FuzzyMatcher.score(query: "term", candidate: "Text Editor Remote Mode")!,
    "contiguous match ranking"
)

let windows = [
    WindowItem(id: 1, processIdentifier: 10, applicationName: "Safari", title: "OpenAI", lastSeenOrder: 0),
    WindowItem(id: 2, processIdentifier: 20, applicationName: "Terminal", title: "cmdamn — swift", lastSeenOrder: 1),
    WindowItem(id: 3, processIdentifier: 30, applicationName: "Notes", title: "Release checklist", lastSeenOrder: 2),
]

var state = SwitcherState()
state.present(windows: windows, mode: .cycling)
check(state.selection?.id == 2, "cycling selects the previously used window")
state.present(windows: windows, mode: .cycling, cycleDirection: .backward)
check(state.selection?.id == 3, "reverse cycling starts at the least-recent window")
state.select(index: 0)
check(state.selection?.id == 1, "pointer selection can choose an exact visible row")
state.moveSelection(by: 1)
check(state.selection?.id == 2, "selection continues cycling after pointer selection")

state.present(windows: windows, mode: .searching)
state.updateQuery("swift")
check(state.visibleWindows.map(\.id) == [2], "window title search")
state.updateQuery("release")
check(state.visibleWindows.map(\.id) == [3], "search result update")
state.updateQuery("")
check(state.visibleWindows == windows, "empty search restores MRU order")

state.present(windows: windows, mode: .cycling)
state.updateQuery("safari open")
check(state.selection?.id == 1, "search combines application and window title")
check(state.mode == .cycling, "typing during a held-command cycle preserves release-to-commit mode")
state.updateQuery("unmatchable-window")
check(state.selection == nil, "no matches cannot activate an unrelated window")
state.moveSelection(by: 1)
check(state.selection == nil, "navigation through empty results is safe")
state.updateQuery("")
check(state.visibleWindows == windows, "clearing a cycle search restores its scoped snapshot")

// Typed workspace search must offer recovery matches without allowing a
// stronger outside match to displace any current-workspace result.
let localWeak = WindowItem(id: 51, processIdentifier: 50, applicationName: "Editor", title: "Product launch notes", lastSeenOrder: 0)
let localStrong = WindowItem(id: 52, processIdentifier: 50, applicationName: "Editor", title: "plan backlog", lastSeenOrder: 1)
let outsideStrong = WindowItem(id: 53, processIdentifier: 60, applicationName: "Editor", title: "plan", lastSeenOrder: 2)
let outsideWeak = WindowItem(id: 54, processIdentifier: 60, applicationName: "Editor", title: "Product launch notes", lastSeenOrder: 3)
check(FuzzyMatcher.score(query: "plan", candidate: outsideStrong.title)! > FuzzyMatcher.score(query: "plan", candidate: localStrong.title)!, "outside fixture must have a stronger fuzzy score than local fixtures")
state.present(windows: [localWeak, localStrong], mode: .cycling, externalWindows: [outsideWeak, outsideStrong])
check(state.visibleWindows == [localWeak, localStrong] && state.externalSectionStart == nil, "outside windows must stay hidden before typing")
state.updateQuery("plan")
check(state.visibleWindows == [localStrong, localWeak, outsideStrong, outsideWeak], "local matches precede higher-scoring external matches with fuzzy ranking inside both sections")
check(state.externalSectionStart == 2 && state.mode == .cycling, "typed cycle must retain release-to-focus mode and expose section boundary")
state.moveSelection(by: 2)
check(state.selection == outsideStrong && state.selectionIsExternal, "keyboard cycling must reach external matches")
state.moveSelection(by: -1)
check(state.selection == localWeak && !state.selectionIsExternal, "reverse cycling must cross back into local matches")
state.moveSelection(by: 3)
check(state.selection == localStrong, "cycling must wrap across the combined result list")
state.updateQuery("")
check(state.visibleWindows == [localWeak, localStrong] && state.externalSectionStart == nil && !state.selectionIsExternal, "clearing query must remove every external result and boundary")
state.updateQuery("   ")
check(state.visibleWindows == [localWeak, localStrong] && state.externalSectionStart == nil, "whitespace alone must not expose all outside windows")
state.updateQuery("unmatchable")
check(state.visibleWindows.isEmpty && state.externalSectionStart == nil && state.selection == nil, "empty results must not leave stale external metadata or selection")
state.present(windows: [localWeak], mode: .cycling, externalWindows: [outsideStrong])
state.updateQuery("plan")
state.updateQuery("plan backlog")
check(state.visibleWindows.isEmpty && state.externalSectionStart == nil, "no-match query must hide an earlier external section")
state.present(windows: [localWeak], mode: .cycling, externalWindows: [windows[2]])
state.updateQuery("release")
check(state.visibleWindows == [windows[2]] && state.externalSectionStart == 0 && state.selectionIsExternal, "outside-only matches must retain a section heading at index zero")
state.present(windows: [], mode: .cycling, externalWindows: [outsideStrong])
check(state.selection == nil && state.visibleWindows.isEmpty, "empty workspace must not initially show outside candidates")
state.updateQuery("plan")
check(state.selection == outsideStrong && state.externalSectionStart == 0, "typing in an empty workspace must recover outside matches")
let sameRuntimeOtherProcess = WindowItem(id: localStrong.id, processIdentifier: 99, applicationName: "Editor", title: "plan elsewhere", lastSeenOrder: 4)
state.present(windows: [localStrong, localStrong], mode: .searching, externalWindows: [localStrong, outsideStrong, outsideStrong, sameRuntimeOtherProcess])
state.updateQuery("plan")
check(state.visibleWindows == [localStrong, outsideStrong, sameRuntimeOtherProcess] && state.externalSectionStart == 1, "deduplicate runtime ID plus PID while retaining distinct same-ID processes")
state.present(windows: [outsideStrong, localWeak], mode: .searching)
state.updateQuery("plan")
check(state.externalSectionStart == nil && state.visibleWindows == [outsideStrong, localWeak], "global search must use one fuzzy-ranked section and clear prior outside context")

let firstActivation = WorkspaceActivation.sequence(windows: [windows[1], windows[2]], preferredID: nil)
check(firstActivation.map(\.id) == [3, 2], "the current MRU workspace window must be raised last")
let reorderedCatalog = [
    WindowItem(id: 3, processIdentifier: 30, applicationName: "Notes", title: "Release checklist", lastSeenOrder: 0),
    WindowItem(id: 2, processIdentifier: 20, applicationName: "Terminal", title: "cmdamn — swift", lastSeenOrder: 1),
]
let repeatedActivation = WorkspaceActivation.sequence(windows: reorderedCatalog, preferredID: 2)
check(repeatedActivation.map(\.id) == [3, 2], "repeated workspace activation must preserve its remembered frontmost window")
check(WorkspaceActivation.sequence(windows: [], preferredID: 2).isEmpty, "empty workspaces must activate safely")

var hoverGate = HoverSelectionGate(x: 100, y: 100)
check(!hoverGate.shouldSelect(x: 100, y: 100), "a stationary pointer must not override keyboard selection")
check(!hoverGate.shouldSelect(x: 101, y: 100), "sub-threshold pointer jitter must not override keyboard selection")
check(hoverGate.shouldSelect(x: 103, y: 100), "deliberate pointer movement must enable hover selection")
check(!hoverGate.shouldSelect(x: 103, y: 100), "hover must require new movement after selection rerenders")

print("All Cmdamn core checks passed")
