import Foundation

public enum FuzzyMatcher {
    public static func score(query: String, candidate: String) -> Int? {
        let needle = normalized(query)
        let haystack = normalized(candidate)
        guard !needle.isEmpty else { return 0 }

        var searchIndex = haystack.startIndex
        var score = 0
        var previousMatch: String.Index?

        for character in needle {
            guard let match = haystack[searchIndex...].firstIndex(of: character) else {
                return nil
            }

            let distance = haystack.distance(from: searchIndex, to: match)
            score += max(1, 12 - distance)

            if match == haystack.startIndex || isBoundary(in: haystack, before: match) {
                score += 14
            }
            if let previousMatch, haystack.index(after: previousMatch) == match {
                score += 8
            }

            previousMatch = match
            searchIndex = haystack.index(after: match)
        }

        score += max(0, 20 - haystack.count)
        return score
    }

    private static func normalized(_ string: String) -> String {
        string.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }

    private static func isBoundary(in text: String, before index: String.Index) -> Bool {
        let previous = text[text.index(before: index)]
        return previous.isWhitespace || previous == "-" || previous == "_" || previous == "/"
    }
}
