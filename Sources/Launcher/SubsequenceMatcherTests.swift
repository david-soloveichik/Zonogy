import Foundation

/// Guardrail tests for `SubsequenceMatcher`: a query matches exactly when each of its words is a
/// subsequence of the candidate. Word boundaries only affect the score, which takes the best way
/// to place each word's characters.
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

        // Every part of a name finds that name.
        for name in ["Photoshop Settings", "BetterTouchTool", "Binary Ninja", "Xcode Cloud", "AltTab"] {
            let characters = Array(name)
            for start in characters.indices {
                for end in start..<characters.count {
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
    }
}
