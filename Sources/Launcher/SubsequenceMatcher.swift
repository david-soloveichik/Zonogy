/// Implements LaunchBar-style fuzzy matching, held to word beginnings, with quality scoring based on
/// position and density.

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
    /// are matched separately: the candidate matches when each word's characters can be placed in
    /// it in order (see `bestScore` for which placements count), wherever the word falls, and each
    /// word is scored by its best placement.
    static func scoreMatch(query: String, candidate: String) -> MatchResult {
        let words = fold(query).split(whereSeparator: \.isWhitespace).map { Array($0) }
        guard !words.isEmpty else {
            return MatchResult(isMatch: true, score: 1.0)
        }

        let characters = CandidateCharacters(candidate)
        // Only a word whose characters appear in order can match: a quick test that spares most
        // candidates the scoring.
        guard words.allSatisfy({ isSubsequence($0, of: characters.folded) }) else {
            return .noMatch
        }

        var rawScore: Double = 0
        var maxScore: Double = 0
        for word in words {
            let wordScore = bestScore(of: word, in: characters)
            guard wordScore > -.infinity else {
                return .noMatch
            }
            rawScore += wordScore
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

    /// The most points `word` can get over every allowed way to place its characters in order, or
    /// -infinity when there is none. The candidate's words are set apart by characters other than
    /// letters and digits. A gap must stay within a word or end at a position with a bonus (see
    /// `bonusFor`), so that scattered characters cannot land inside another word. The first
    /// character must also be at a position with a bonus, unless the second directly follows it.
    ///
    /// A character gets `scoreMatch` plus its position's bonus (doubled for the word's first
    /// character). One that directly follows the character before it gets `bonusConsecutive`; one
    /// that comes after a gap loses `gapPenaltyExtension` per character skipped, and
    /// `gapPenaltyStart` too unless the character before it also came after a gap.
    private static func bestScore(of word: [Character], in characters: CandidateCharacters) -> Double {
        let candidate = characters.folded
        let unplaced = [Double](repeating: -.infinity, count: candidate.count)
        // The best points for the characters placed so far, by the position of the latest one and
        // by whether it came after a gap. A first character at a position without a bonus is kept
        // apart, as only a character directly after it may follow it.
        var direct = unplaced
        var afterGap = unplaced
        var firstInsideWord = unplaced
        for position in candidate.indices where candidate[position] == word[0] {
            let bonus = bonusFor(characters, at: position)
            let points = scoreMatch + bonus * firstCharMultiplier
            if bonus > 0 {
                direct[position] = points
            } else {
                firstInsideWord[position] = points
            }
        }

        for character in word.dropFirst() {
            var nextDirect = unplaced
            var nextAfterGap = unplaced
            // The best points over the earlier positions a gap away: all of them, for a position
            // with a bonus, and those in the same word, for any other. A gap costs the same
            // for each character skipped, so each total is kept offset by its own position, and the
            // current position's offset then completes the cost of the gap between the two.
            var bestBefore = -Double.infinity
            var bestBeforeInWord = -Double.infinity
            var wordStart = 0
            for position in candidate.indices.dropFirst() {
                if isSeparator(candidate[position - 1]) {
                    wordStart = position
                    bestBeforeInWord = -.infinity
                }
                if position >= 2 {
                    let earlier = position - 2
                    let points = max(direct[earlier] + gapPenaltyStart, afterGap[earlier]) - gapPenaltyExtension * Double(earlier)
                    bestBefore = max(bestBefore, points)
                    if earlier >= wordStart {
                        bestBeforeInWord = max(bestBeforeInWord, points)
                    }
                }
                guard candidate[position] == character else { continue }

                let bonus = bonusFor(characters, at: position)
                let characterScore = scoreMatch + bonus
                nextDirect[position] = max(direct[position - 1], afterGap[position - 1], firstInsideWord[position - 1])
                    + bonusConsecutive + characterScore
                nextAfterGap[position] = (bonus > 0 ? bestBefore : bestBeforeInWord)
                    + gapPenaltyExtension * Double(position - 1) + characterScore
            }
            direct = nextDirect
            afterGap = nextAfterGap
            firstInsideWord = unplaced
        }

        return max(direct.max() ?? -.infinity, afterGap.max() ?? -.infinity)
    }

    /// Whether `character` sets words apart: anything but a letter or digit.
    private static func isSeparator(_ character: Character) -> Bool {
        !character.isLetter && !character.isNumber
    }

    /// The bonus for the character at `index`: positive at a word's start, at a capital after a
    /// lowercase letter, and at a digit after a non-digit.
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

        // After punctuation or another separator
        if isSeparator(prevChar) {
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
