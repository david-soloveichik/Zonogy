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

    /// Returns detailed match result with quality score. The query's words, set apart by spaces,
    /// are matched separately: the candidate matches when each word's characters appear in it in
    /// order, wherever the word falls, and each word is scored by the best way to place them.
    static func scoreMatch(query: String, candidate: String) -> MatchResult {
        let words = fold(query).split(whereSeparator: \.isWhitespace).map { Array($0) }
        guard !words.isEmpty else {
            return MatchResult(isMatch: true, score: 1.0)
        }

        let characters = CandidateCharacters(candidate)
        guard words.allSatisfy({ isSubsequence($0, of: characters.folded) }) else {
            return .noMatch
        }

        var rawScore: Double = 0
        var maxScore: Double = 0
        for word in words {
            rawScore += bestScore(of: word, in: characters)
            let length = Double(word.count)
            maxScore += length * (scoreMatch + bonusBoundaryWhite * firstCharMultiplier) + (length - 1) * bonusConsecutive
        }

        // Normalize score to 0.0-1.0
        return MatchResult(isMatch: true, score: max(0, min(1, rawScore / maxScore)))
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private static func isSubsequence(_ word: [Character], of candidate: [Character]) -> Bool {
        var matched = 0
        for character in candidate where matched < word.count && character == word[matched] {
            matched += 1
        }
        return matched == word.count
    }

    /// The most points `word`, a subsequence of the candidate, can get over every way to place its
    /// characters in order. A character gets `scoreMatch` plus its position's bonus (doubled for
    /// the word's first character). One that directly follows the character before it gets
    /// `bonusConsecutive`; one that comes after a gap loses `gapPenaltyExtension` per character
    /// skipped, and `gapPenaltyStart` too unless the character before it also came after a gap.
    private static func bestScore(of word: [Character], in characters: CandidateCharacters) -> Double {
        let candidate = characters.folded
        // The best points for the characters placed so far, by the position of the latest one and
        // by whether it came after a gap.
        var direct = [Double](repeating: -.infinity, count: candidate.count)
        var afterGap = direct
        for position in candidate.indices where candidate[position] == word[0] {
            direct[position] = scoreMatch + bonusFor(characters, at: position) * firstCharMultiplier
        }

        for character in word.dropFirst() {
            var nextDirect = [Double](repeating: -.infinity, count: candidate.count)
            var nextAfterGap = nextDirect
            // The best points over the earlier positions a gap away. A gap costs the same for each
            // character skipped, so each total is kept offset by its own position, and the current
            // position's offset then completes the cost of the gap between the two.
            var bestDirectBefore = -Double.infinity
            var bestAfterGapBefore = -Double.infinity
            for position in candidate.indices.dropFirst() {
                if position >= 2 {
                    let earlier = position - 2
                    bestDirectBefore = max(bestDirectBefore, direct[earlier] - gapPenaltyExtension * Double(earlier))
                    bestAfterGapBefore = max(bestAfterGapBefore, afterGap[earlier] - gapPenaltyExtension * Double(earlier))
                }
                guard candidate[position] == character else { continue }

                let characterScore = scoreMatch + bonusFor(characters, at: position)
                nextDirect[position] = max(direct[position - 1], afterGap[position - 1]) + bonusConsecutive + characterScore
                nextAfterGap[position] = max(bestDirectBefore + gapPenaltyStart, bestAfterGapBefore)
                    + gapPenaltyExtension * Double(position - 1) + characterScore
            }
            direct = nextDirect
            afterGap = nextAfterGap
        }

        return max(direct.max() ?? -.infinity, afterGap.max() ?? -.infinity)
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
