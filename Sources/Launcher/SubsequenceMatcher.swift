/// Implements LaunchBar-style fuzzy matching with quality scoring based on position and density.

import Foundation

struct MatchResult {
    let isMatch: Bool
    let score: Double  // 0.0 to 1.0, normalized match quality

    static let noMatch = MatchResult(isMatch: false, score: 0)
}

enum SubsequenceMatcher {
    // Scoring constants (inspired by fzf)
    private static let scoreMatch: Double = 16
    private static let bonusBoundaryWhite: Double = 10
    private static let bonusBoundary: Double = 8
    private static let bonusCamel: Double = 7
    private static let bonusConsecutive: Double = 4
    private static let gapPenaltyStart: Double = -3
    private static let gapPenaltyExtension: Double = -1
    private static let firstCharMultiplier: Double = 2

    /// A candidate's characters as matched, with case and accents folded away, and as written.
    /// Folding can change how many characters there are ("ß" becomes "ss"); the written characters
    /// then no longer line up with the folded ones and are left out.
    private struct CandidateCharacters {
        let folded: [Character]
        let written: [Character]?

        init(_ candidate: String) {
            folded = Array(fold(candidate))
            let writtenCharacters = Array(candidate)
            written = writtenCharacters.count == folded.count ? writtenCharacters : nil
        }
    }

    /// Returns detailed match result with quality score
    static func scoreMatch(query: String, candidate: String) -> MatchResult {
        guard !query.isEmpty else {
            return MatchResult(isMatch: true, score: 1.0)
        }
        guard !candidate.isEmpty else {
            return .noMatch
        }

        let normalizedQuery = Array(fold(query))
        let characters = CandidateCharacters(candidate)

        // The query matches exactly when it is a subsequence of the candidate. Which occurrence each
        // character takes only affects the score, so the search below stays within these bounds.
        guard let latestIndices = latestMatchIndices(of: normalizedQuery, in: characters.folded) else {
            return .noMatch
        }

        var candidateSearchStart = 0
        var prevMatchIndex: Int?
        var isFirstChar = true
        var rawScore: Double = 0
        var inGap = false

        for (queryChar, latestIndex) in zip(normalizedQuery, latestIndices) {
            // Find best match for this query character
            let matchIndex = findBestMatch(
                for: queryChar,
                in: characters,
                startingFrom: candidateSearchStart,
                through: latestIndex,
                isConsecutivePreferred: !isFirstChar
            )

            // Calculate gap penalty
            if let prev = prevMatchIndex {
                let gapLength = matchIndex - prev - 1
                if gapLength > 0 {
                    if !inGap {
                        rawScore += gapPenaltyStart
                        inGap = true
                    }
                    rawScore += Double(gapLength) * gapPenaltyExtension
                } else {
                    // Consecutive match bonus
                    rawScore += bonusConsecutive
                    inGap = false
                }
            }

            // Calculate match bonus based on position
            let bonus = bonusFor(characters, at: matchIndex)
            let charScore = scoreMatch + (isFirstChar ? bonus * firstCharMultiplier : bonus)

            rawScore += charScore
            prevMatchIndex = matchIndex
            candidateSearchStart = matchIndex + 1
            isFirstChar = false
        }

        // Normalize score to 0.0-1.0
        let queryLength = Double(normalizedQuery.count)
        let maxScore = queryLength * (scoreMatch + bonusBoundaryWhite * firstCharMultiplier)
            + max(0, queryLength - 1) * bonusConsecutive
        let normalizedScore = max(0, min(1, rawScore / maxScore))

        return MatchResult(isMatch: true, score: normalizedScore)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    /// The latest position each query character can take with the rest of the query still fitting
    /// after it, or nil when the query is not a subsequence of the candidate.
    private static func latestMatchIndices(of query: [Character], in candidate: [Character]) -> [Int]? {
        var latestIndices: [Int] = []
        var end = candidate.endIndex
        for queryChar in query.reversed() {
            guard let index = candidate[..<end].lastIndex(of: queryChar) else {
                return nil
            }
            latestIndices.append(index)
            end = index
        }
        return latestIndices.reversed()
    }

    /// The occurrence of `char` with the best bonus from `start` through `latest`, which is itself
    /// an occurrence.
    private static func findBestMatch(
        for char: Character,
        in characters: CandidateCharacters,
        startingFrom start: Int,
        through latest: Int,
        isConsecutivePreferred: Bool
    ) -> Int {
        var bestMatch = latest
        var bestBonus: Double = -.infinity

        for index in start...latest where characters.folded[index] == char {
            let bonus = bonusFor(characters, at: index)

            // Strong preference for consecutive matches when continuing a run
            let effectiveBonus = isConsecutivePreferred && index == start ? bonus + 100 : bonus

            if effectiveBonus > bestBonus {
                bestBonus = effectiveBonus
                bestMatch = index
            }

            // If we found a boundary match, stop searching (good enough)
            if bonus >= bonusBoundary { break }
        }

        return bestMatch
    }

    private static func bonusFor(_ characters: CandidateCharacters, at index: Int) -> Double {
        // Start of string
        if index == 0 {
            return bonusBoundaryWhite
        }

        let prevChar = characters.folded[index - 1]

        // After whitespace
        if prevChar.isWhitespace {
            return bonusBoundaryWhite
        }

        // After common delimiters
        if "-_./".contains(prevChar) {
            return bonusBoundary
        }

        // Number boundary
        if !prevChar.isNumber && characters.folded[index].isNumber {
            return bonusCamel
        }

        // camelCase: a case transition in the written characters
        if let written = characters.written, written[index - 1].isLowercase && written[index].isUppercase {
            return bonusCamel
        }

        return 0
    }
}
