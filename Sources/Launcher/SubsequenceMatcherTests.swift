import Foundation

/// Guardrail tests for `SubsequenceMatcher`: a query matches when each of its words can be placed in
/// the candidate in order, where every gap stays within a word or ends where a word begins, and the
/// first character sits where a word begins unless the second directly follows it. The score takes
/// the best such placement.
enum SubsequenceMatcherTests {
    static func run() {
        func matches(_ query: String, _ candidate: String) -> Bool {
            SubsequenceMatcher.scoreMatch(query: query, candidate: candidate).isMatch
        }
        func score(_ query: String, _ candidate: String) -> Double {
            SubsequenceMatcher.scoreMatch(query: query, candidate: candidate).score
        }

        // A later word boundary must not cost a match: "s" may not jump to "Settings" and strand "hop".
        check(matches("shop", "Photoshop Settings"), "a later word starting with the query's letter should not hide the match")
        check(
            score("shop", "Photoshop Settings") == score("shop", "Photoshop"),
            "the in-word run should score the same with or without a later word"
        )
        // Nor may a later capital: "t" may not jump to "Touch" and strand "er".
        check(matches("ter", "BetterTouchTool"), "a later capital should not hide the match")

        // Every part of a name finds that name, when it starts with two characters of one word.
        for name in ["Photoshop Settings", "BetterTouchTool", "Binary Ninja", "Xcode Cloud", "AltTab"] {
            let characters = Array(name)
            for start in characters.indices.dropLast() where !characters[start].isWhitespace && !characters[start + 1].isWhitespace {
                for end in (start + 1)..<characters.count {
                    let query = String(characters[start...end])
                    check(matches(query, name), "\"\(query)\" should match \"\(name)\"")
                }
            }
        }

        // A word boundary is still preferred when the rest of the query fits after it.
        check(
            score("ps", "Photoshop Settings") > score("ps", "Photoshop"),
            "the initial of a later word should outscore a letter inside a word"
        )

        // Accents do not change a score: bonuses read the written character at the matched position.
        check(
            score("p", "CaféPad") == score("p", "CafePad"),
            "a capital after an accented letter should keep its bonus"
        )
        check(
            score("2", "Café2Go") == score("2", "Cafe2Go"),
            "a digit after an accented letter should keep its bonus"
        )
        // A letter that folds into several characters still matches, and so does the rest of the name.
        check(matches("strasse", "Straße"), "ß should match ss")
        check(matches("դու", "Ես և դու"), "a name should match to its end after a letter that grows when folded")

        // Characters must appear in order, ignoring case and accents.
        check(matches("ff", "Firefox"), "characters need not be consecutive")
        check(matches("RESUME", "Résumé"), "matching should ignore case and accents")
        check(!matches("pohs", "Photoshop"), "characters out of order should not match")
        check(!matches("shopx", "Photoshop Settings"), "a character the name lacks should not match")
        check(matches("", "Photoshop"), "an empty query should match everything")
        check(!matches("shop", ""), "nothing but an empty query should match an empty name")

        // A gap stays within a word or ends where a word begins, so scattered characters do not land
        // inside another word.
        check(matches("msg", "Messages") && matches("ffox", "Firefox"), "characters may be skipped within a word")
        check(matches("vsc", "Visual Studio Code"), "a gap may end where a word begins")
        check(!matches("dict", "Digital Color Meter"), "a gap should not end inside another word")
        check(
            !matches("trash", "Stochastic Thermodynamics and Computer Science Theory"),
            "characters scattered over a long name should not match inside a later word"
        )
        // A capital after a lowercase letter or a digit after a letter begins a word, and so does a
        // character after punctuation.
        check(matches("g", "ChatGPT"), "a capital after a lowercase letter should begin a word")
        check(matches("2", "S26 Unconventional Computation"), "a digit after a letter should begin a word")
        check(matches("c", "general (Channel)"), "a character after punctuation should begin a word")

        // A query word starts where a word begins, unless its first two characters are together.
        check(matches("cal", "Fantastical"), "a word may start inside a word when its first two characters are together")
        check(!matches("c", "Fantastical"), "a lone character should match only where a word begins")
        check(!matches("msg", "System Settings"), "a word should not start with a lone character inside a word")
        // A placement the rule rules out does not count for the score either: "a" then "b" inside
        // "xab" would score higher, but only "ab" spelled out inside "xab" counts.
        check(score("ab", "a xab") == 36.0 / 76.0, "a gap ending inside another word should not count, even when it would score higher")

        // The query's words are matched separately, in any order, and each must match.
        let title = "main.swift — Zonogy"
        check(matches("zonogy main", title), "words should match in any order")
        check(score("zonogy main", title) == score("main zonogy", title), "the order of the words should not change the score")
        check(score("  main   zonogy ", title) == score("main zonogy", title), "extra spaces should not change the score")
        check(!matches("zonogy xyz", title), "every word should have to match")

        // A word is scored by the best way to place its characters, not the first one found: "m"
        // may not settle on "Meeting" when "main" stands whole later in the text.
        check(
            score("main", "Meeting notes — main.swift") == score("main", "main.swift"),
            "a word spelled out later in the text should score as it does at the start"
        )
        check(
            score("main", "Meeting notes — main.swift") > score("main", "Migration Assistant"),
            "a word spelled out in the text should outscore scattered letters"
        )

        // A gap costs its start penalty only when the character before it did not itself come
        // after a gap: "b" and "c" each come after a gap in "aXbYc", and only "b" pays for the start.
        check(score("abc", "aXbYc") == 63.0 / 116.0, "back-to-back gaps should pay the start penalty once")
        // A character that directly follows the one before it ends that: "d" pays for a start again.
        check(score("abcd", "aXbcYd") == 80.0 / 156.0, "a gap after a consecutive match should pay the start penalty again")

        // A match uses the characters of each word's best placement.
        func matchedOffsets(_ query: String, _ candidate: String) -> [Int] {
            Array(SubsequenceMatcher.scoreMatch(query: query, candidate: candidate).matchedOffsets)
        }
        check(matchedOffsets("ps", "Photoshop Settings") == [0, 10], "a gap should reach the initial of a later word")
        check(matchedOffsets("shop", "Photoshop Settings") == [5, 6, 7, 8], "a word may start inside a word")
        // The best placement through "b" uses "A", but back-to-back gaps pay the start penalty once,
        // so the best placement of "abc" goes through "a".
        check(matchedOffsets("abc", "aAbxc") == [0, 2, 4], "a placement should be the best one overall, not the best at each step")
        check(matchedOffsets("foo", "Foo Foo") == [0, 1, 2], "of equal placements, the first should be used")
        check(
            matchedOffsets("zonogy main", "main.swift — Zonogy") == [0, 1, 2, 3, 13, 14, 15, 16, 17, 18],
            "each word should use its own characters"
        )
        check(matchedOffsets("strasse", "Straße").isEmpty, "a name that grows when folded should report no characters")
    }
}
