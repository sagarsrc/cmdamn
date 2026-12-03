import XCTest
@testable import CmdamnCore

final class FuzzyMatcherTests: XCTestCase {
    func testMatchingIsCaseAndDiacriticInsensitive() {
        XCTAssertNotNil(FuzzyMatcher.score(query: "resume", candidate: "Résumé Editor"))
    }

    func testMatchingRejectsMissingCharacters() {
        XCTAssertNil(FuzzyMatcher.score(query: "xyz", candidate: "Safari"))
    }

    func testContiguousMatchesRankAboveScatteredMatches() {
        let contiguous = FuzzyMatcher.score(query: "term", candidate: "Terminal")!
        let scattered = FuzzyMatcher.score(query: "term", candidate: "Text Editor Remote Mode")!
        XCTAssertGreaterThan(contiguous, scattered)
    }
}
