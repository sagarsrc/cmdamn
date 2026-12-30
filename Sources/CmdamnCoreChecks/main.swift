import CmdamnCore
import Foundation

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

var adoption = NewWindowAdoption()
check(adoption.newArrivals(in: Array(windows.prefix(2))).isEmpty, "adoption seeds existing windows")
check(adoption.newArrivals(in: windows).map(\.id) == [3], "adoption detects new identities")
check(adoption.newArrivals(in: []).isEmpty, "empty discovery does not create arrivals")
check(adoption.newArrivals(in: windows.reversed()).isEmpty, "catalog gaps and recency changes do not re-adopt windows")
let newSessionWindow = WindowItem(id: 3, processIdentifier: 30, applicationName: "Notes", title: "Release checklist", lastSeenOrder: 0, sessionIdentifier: "new-session")
check(adoption.newArrivals(in: windows + [newSessionWindow]).map(\.sessionIdentifier) == ["new-session"], "adoption distinguishes catalog sessions")
adoption.reset()
check(adoption.newArrivals(in: windows).isEmpty, "restarted adoption reseeds existing windows")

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

// Local priority applies only to actual keyword matches. Scattered fuzzy
// letters must not hide the best matching window in another workspace.
check(KeywordMatcher.score(query: "plan", applicationName: "Editor", title: "Product launch notes") == nil,
      "scattered letters do not satisfy a keyword")
check(KeywordMatcher.score(query: "  SWIFT\tterminal\n", applicationName: "Terminal", title: "cmdamn — swift") != nil,
      "keywords match across app and title in either order with arbitrary whitespace")
check(KeywordMatcher.score(query: "resume editor", applicationName: "Editor", title: "Résumé") != nil,
      "keyword search folds case and diacritics")
check(KeywordMatcher.score(query: "swift missing", applicationName: "Terminal", title: "cmdamn — swift") == nil,
      "every keyword must match")
check(KeywordMatcher.score(query: "term", applicationName: "Terminal", title: "Build") != nil,
      "partial words remain direct keyword matches")
check(KeywordMatcher.fuzzyScore(query: "sft trm", applicationName: "Terminal", title: "cmdamn — swift") != nil,
      "fuzzy abbreviations match multiple keywords in either order across fields")
check(KeywordMatcher.fuzzyScore(query: "sft xyz", applicationName: "Terminal", title: "cmdamn — swift") == nil,
      "fuzzy search still requires every keyword")
for query in ["terimnal", "termnal", "termxinal", "termimal", "terim"] {
    check(KeywordMatcher.fuzzyScore(query: query, applicationName: "Terminal", title: "Build") != nil,
          "typo search handles swapped, missing, extra, and wrong letters, including incomplete typing: \(query)")
}
check(KeywordMatcher.fuzzyScore(query: "chorme reserach", applicationName: "Chrome", title: "Research notes") != nil,
      "multiple misspelled keywords match across app and title")
let typoWindow = WindowItem(id: 55, processIdentifier: 60, applicationName: "Chrome", title: "Research notes", lastSeenOrder: 4)
state.present(windows: [windows[1]], mode: .cycling, externalWindows: [typoWindow])
state.updateQuery("chorme reserach")
check(state.selection == typoWindow && state.selectionIsExternal && state.externalSectionStart == 0,
      "misspelled search highlights the matching window in another workspace")
state.updateQuery("chorme xyz")
check(state.selection == nil, "typo tolerance must not select a window when another keyword has no match")
let scatteredLocal = WindowItem(id: 50, processIdentifier: 50, applicationName: "Editor", title: "Product launch notes", lastSeenOrder: 0)
let localWeak = WindowItem(id: 51, processIdentifier: 50, applicationName: "Editor", title: "Product plan launch notes", lastSeenOrder: 0)
let localStrong = WindowItem(id: 52, processIdentifier: 50, applicationName: "Editor", title: "plan backlog", lastSeenOrder: 1)
let outsideStrong = WindowItem(id: 53, processIdentifier: 60, applicationName: "Editor", title: "plan", lastSeenOrder: 2)
let outsideWeak = WindowItem(id: 54, processIdentifier: 60, applicationName: "Editor", title: "Product plan launch notes", lastSeenOrder: 3)
check(KeywordMatcher.score(query: "plan", applicationName: outsideStrong.applicationName, title: outsideStrong.title)!
      > KeywordMatcher.score(query: "plan", applicationName: localStrong.applicationName, title: localStrong.title)!,
      "outside fixture must have a stronger keyword score than local fixtures")
state.present(windows: [scatteredLocal], mode: .cycling, externalWindows: [outsideWeak, outsideStrong])
state.updateQuery("plan")
check(state.selection == outsideStrong && state.selectionIsExternal && state.externalSectionStart == 1
      && state.visibleWindows == [scatteredLocal, outsideStrong, outsideWeak],
      "best external keyword match is highlighted above a local fuzzy hit while keeping both sections")
state.updateQuery("editor plan")
check(state.selection == outsideStrong && state.visibleWindows == [scatteredLocal, outsideStrong, outsideWeak],
      "app and title keywords rank across all workspaces")
state.present(windows: [windows[1]], mode: .cycling, externalWindows: [windows[0]])
state.updateQuery("trm sft")
check(state.selection == windows[1] && !state.selectionIsExternal,
      "fuzzy-only keyword matches remain selectable in the current workspace")
state.present(windows: [windows[0]], mode: .cycling, externalWindows: [windows[1]])
state.updateQuery("sft trm")
check(state.selection == windows[1] && state.selectionIsExternal && state.externalSectionStart == 0,
      "fuzzy-only keyword matches are recovered from other workspaces")
state.present(windows: [scatteredLocal], mode: .cycling, externalWindows: [outsideStrong])
state.updateQuery("pln")
check(state.selection == scatteredLocal && state.externalSectionStart == 1,
      "current workspace retains preference when both sections only have fuzzy matches")
state.present(windows: [localWeak, localStrong], mode: .cycling, externalWindows: [outsideWeak, outsideStrong])
check(state.visibleWindows == [localWeak, localStrong] && state.externalSectionStart == nil, "outside windows must stay hidden before typing")
state.updateQuery("plan")
check(state.visibleWindows == [localStrong, localWeak, outsideStrong, outsideWeak] && state.selection == localStrong,
      "local keyword matches are highlighted ahead of stronger external matches, with ranking inside both sections")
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
check(state.externalSectionStart == nil && state.visibleWindows == [outsideStrong, localWeak], "global search must use one keyword-ranked section and clear prior outside context")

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

var viewport = SwitcherViewport()
viewport.reveal(selection: 1, count: 12, capacity: 5, externalStart: nil)
viewport.reveal(selection: 4, count: 12, capacity: 5, externalStart: nil)
check(viewport.indices == Array(0..<5), "selecting a visible row must not recenter it")
viewport.reveal(selection: 5, count: 12, capacity: 5, externalStart: nil)
check(viewport.indices == Array(1..<6), "keyboard selection past the edge advances by one row")
check(viewport.scroll(by: 1, selection: 3) == 3 && viewport.indices == Array(2..<7),
      "scrolling advances the list and keeps a visible selection")
check(viewport.scroll(by: 3, selection: 3) == 5 && viewport.indices == Array(5..<10),
      "scrolling a selection out of view selects the nearest visible row")
viewport.reveal(selection: 0, count: 12, capacity: 5, externalStart: nil)
check(viewport.indices == Array(0..<5), "keyboard wrap reveals the first row")

viewport = SwitcherViewport()
viewport.reveal(selection: 0, count: 12, capacity: 4, externalStart: 8)
viewport.reveal(selection: 8, count: 12, capacity: 4, externalStart: 8)
check(viewport.indices == [0, 1, 2, 8], "hovering a visible cross-workspace result must keep its row in place")
viewport.reveal(selection: 0, count: 12, capacity: 1, externalStart: 8)
check(viewport.indices == [0], "a single-row viewport must keep the local selection visible")
viewport.reveal(selection: 0, count: 0, capacity: 1, externalStart: nil)
check(viewport.indices.isEmpty && viewport.scroll(by: 1, selection: 0) == nil, "empty results cannot scroll")

let workspaceA = UUID(), workspaceB = UUID()
var workspaceCycle = WorkspaceCycleState(workspaceIDs: [workspaceA, workspaceB], activeID: workspaceA)
workspaceCycle.advance(backward: false)
check(workspaceCycle.selection == workspaceB, "workspace preview starts at the next workspace")
workspaceCycle.advance(backward: false)
check(workspaceCycle.selection == nil, "workspace preview includes Uncategorized")
workspaceCycle.advance(backward: false)
check(workspaceCycle.selection == workspaceA, "workspace preview wraps in saved order")
workspaceCycle.advance(backward: true)
check(workspaceCycle.selection == nil, "reverse preview wraps through Uncategorized")
workspaceCycle.select(index: 1)
check(workspaceCycle.selection == workspaceB, "clicking a workspace changes the preview selection")
workspaceCycle.select(index: 99)
check(workspaceCycle.selection == workspaceB, "invalid workspace selection is ignored")
var onlyUncategorized = WorkspaceCycleState(workspaceIDs: [], activeID: nil)
onlyUncategorized.advance(backward: true)
check(onlyUncategorized.selection == nil && onlyUncategorized.selectedIndex == 0, "single empty workspace previews safely")
let missingWorkspace = WorkspaceCycleState(workspaceIDs: [workspaceA], activeID: UUID())
check(missingWorkspace.selection == nil, "stale active workspace falls back to Uncategorized")

var recency = WindowRecency()
recency.observed(1, since: recency.revision, at: 0)
let oldScan = recency.revision
recency.requested(2, at: 0.1)
recency.observed(1, since: oldScan, at: 0.2)
check(recency.ordered(windows).map(\.id) == [2, 1, 3], "slow discovery must not undo a newer activation's MRU order")
let activationRevision = recency.revision
recency.observed(1, since: activationRevision, at: 0.3)
check(recency.ordered(windows).first?.id == 2, "focus observed before an activation settles must not rewind recency")
recency.observed(2, since: activationRevision, at: 0.4)
recency.observed(1, since: activationRevision, at: 0.45)
check(recency.ordered(windows).first?.id == 2, "confirmation invalidates discovery that began before focus settled")
recency.observed(1, since: recency.revision, at: 0.5)
check(recency.ordered(windows).first?.id == 1, "confirmed manual focus updates recency immediately")
for index in 0..<100 {
    let stale = recency.revision
    let id = UInt32(index % 2 + 1)
    recency.requested(id, at: Double(index + 1))
    recency.observed(id == 1 ? 2 : 1, since: stale, at: Double(index + 1) + 0.1)
    check(recency.ordered(windows).first?.id == id, "rapid toggles retain the most recent requested window")
}
recency.requested(3, at: 200)
recency.observed(1, since: recency.revision, at: 202)
check(recency.ordered(windows).first?.id == 1, "a failed activation cannot pin MRU forever")
recency.retain([2, 3])
let remaining = recency.ordered(Array(windows.dropFirst()))
check(remaining.map(\.lastSeenOrder) == [0, 1], "recency ranks remain contiguous after a window closes")
check(remaining.first?.processIdentifier == windows.first(where: { $0.id == remaining.first?.id })?.processIdentifier, "recency preserves exact window identity")

print("All Cmdamn core checks passed")
