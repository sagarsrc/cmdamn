import Foundation

/// Every whitespace-separated keyword must occur as contiguous text. Keywords
/// may appear in any order, including across the application name and title.
public enum KeywordMatcher {
    /// Fallback for abbreviations and typing mistakes. Every keyword must
    /// still match a field, allowing separated letters or a few nearby edits.
    public static func fuzzyScore(query: String, applicationName: String, title: String) -> Int? {
        let keywords = Set(normalized(query).split(whereSeparator: \.isWhitespace).map(String.init))
        var total = 0
        for keyword in keywords {
            guard let best = [FuzzyMatcher.score(query: keyword, candidate: applicationName),
                              FuzzyMatcher.score(query: keyword, candidate: title),
                              typoScore(keyword: keyword, in: applicationName),
                              typoScore(keyword: keyword, in: title)]
                .compactMap({ $0 }).max() else { return nil }
            total += best
        }
        return total
    }

    private static func typoScore(keyword: String, in text: String) -> Int? {
        let needle = Array(keyword)
        guard (3...64).contains(needle.count) else { return nil }
        let limit = needle.count >= 6 ? 2 : 1
        let words = normalized(text).split { !$0.isLetter && !$0.isNumber }
        var best: Int?
        for word in words {
            // Also compare word prefixes so a typo does not remove the result
            // midway through typing a longer app name or filename.
            let candidate = Array(word.prefix(needle.count + limit))
            for length in max(1, needle.count - limit)...(needle.count + limit) where length <= candidate.count {
                let distance = editDistance(needle, Array(candidate.prefix(length)))
                guard distance <= limit else { continue }
                let score = 45 - distance * 12 + (length == word.count ? 8 : 0)
                best = max(best ?? score, score)
            }
        }
        return best
    }

    /// Optimal string alignment distance includes adjacent transpositions,
    /// unlike plain Levenshtein: "chorme" is one edit away from "chrome".
    private static func editDistance(_ needle: [Character], _ candidate: [Character]) -> Int {
        var previous = Array(0...candidate.count)
        var twoBack = previous
        for row in 1...needle.count {
            var current = [row] + Array(repeating: 0, count: candidate.count)
            for column in 1...candidate.count {
                current[column] = min(previous[column] + 1, current[column - 1] + 1,
                                      previous[column - 1] + (needle[row - 1] == candidate[column - 1] ? 0 : 1))
                if row > 1, column > 1, needle[row - 1] == candidate[column - 2], needle[row - 2] == candidate[column - 1] {
                    current[column] = min(current[column], twoBack[column - 2] + 1)
                }
            }
            twoBack = previous
            previous = current
        }
        return previous[candidate.count]
    }

    public static func score(query: String, applicationName: String, title: String) -> Int? {
        let app = normalized(applicationName)
        let title = normalized(title)
        let keywords = Set(normalized(query).split(whereSeparator: \.isWhitespace).map(String.init))
        guard !keywords.isEmpty else { return 0 }
        var total = 0
        for keyword in keywords {
            guard let best = [score(keyword: keyword, in: app), score(keyword: keyword, in: title)]
                .compactMap({ $0 }).max() else { return nil }
            total += best
        }
        return total
    }

    private static func score(keyword: String, in text: String) -> Int? {
        var best: Int?
        var start = text.startIndex
        while start < text.endIndex, let range = text.range(of: keyword, range: start..<text.endIndex) {
            let before = range.lowerBound == text.startIndex || !text[text.index(before: range.lowerBound)].isLetterOrNumber
            let after = range.upperBound == text.endIndex || !text[range.upperBound].isLetterOrNumber
            let score = 10 + (before ? 20 : 0) + (after ? 10 : 0)
                + (range.lowerBound == text.startIndex ? 10 : 0) + (text == keyword ? 30 : 0)
            best = max(best ?? score, score)
            start = text.index(after: range.lowerBound)
        }
        return best
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
}

private extension Character {
    var isLetterOrNumber: Bool { isLetter || isNumber }
}
