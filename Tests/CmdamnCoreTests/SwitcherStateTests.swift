import XCTest
@testable import CmdamnCore

final class SwitcherStateTests: XCTestCase {
    private let windows = [
        WindowItem(id: 1, processIdentifier: 10, applicationName: "Safari", title: "OpenAI", lastSeenOrder: 0),
        WindowItem(id: 2, processIdentifier: 20, applicationName: "Terminal", title: "cmdamn — swift", lastSeenOrder: 1),
        WindowItem(id: 3, processIdentifier: 30, applicationName: "Notes", title: "Release checklist", lastSeenOrder: 2),
    ]

    func testCyclingStartsAtPreviouslyUsedWindow() {
        var state = SwitcherState()
        state.present(windows: windows, mode: .cycling)
        XCTAssertEqual(state.selection?.id, 2)
    }

    func testReverseCyclingStartsAtLastWindow() {
        var state = SwitcherState()
        state.present(windows: windows, mode: .cycling, cycleDirection: .backward)
        XCTAssertEqual(state.selection?.id, 3)
    }

    func testReverseCyclingWithTwoWindowsSelectsTheOtherWindow() {
        var state = SwitcherState()
        state.present(windows: Array(windows.prefix(2)), mode: .cycling, cycleDirection: .backward)
        XCTAssertEqual(state.selection?.id, 2)
    }

    func testCyclingWrapsInBothDirections() {
        var state = SwitcherState()
        state.present(windows: windows, mode: .searching)
        state.moveSelection(by: -1)
        XCTAssertEqual(state.selection?.id, 3)
        state.moveSelection(by: 1)
        XCTAssertEqual(state.selection?.id, 1)
    }

    func testSearchMatchesApplicationAndWindowTitle() {
        var state = SwitcherState()
        state.present(windows: windows, mode: .searching)
        state.updateQuery("swift")
        XCTAssertEqual(state.visibleWindows.map(\.id), [2])
        state.updateQuery("release")
        XCTAssertEqual(state.visibleWindows.map(\.id), [3])
    }

    func testEmptySearchRestoresMruOrder() {
        var state = SwitcherState()
        state.present(windows: windows, mode: .searching)
        state.updateQuery("safari")
        state.updateQuery("")
        XCTAssertEqual(state.visibleWindows, windows)
        XCTAssertEqual(state.selectedIndex, 0)
    }
}
