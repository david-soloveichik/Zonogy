import Foundation

/// Guardrail tests for `LaunchItem.matchScore`: a query is scored against the name and the alias,
/// and the better of the two counts.
enum LaunchItemTests {
    static func run() {
        func item(_ name: String, alias: String? = nil) -> LaunchItem {
            LaunchItem(
                url: URL(fileURLWithPath: "/Applications/\(name).app"),
                displayName: name,
                icon: nil,
                kind: .application,
                alias: alias
            )
        }
        func score(_ query: String, _ candidate: String) -> Double {
            SubsequenceMatcher.scoreMatch(query: query, candidate: candidate).score
        }

        let firefox = item("Firefox", alias: "fox")

        check(firefox.matchScore(for: "fire") == score("fire", "Firefox"), "a query only the name matches should take the name's score")
        check(score("fo", "fox") > score("fo", "Firefox"), "the alias should be the better match for this query")
        check(firefox.matchScore(for: "fo") == score("fo", "fox"), "the alias should count when it matches better than the name")
        check(firefox.matchScore(for: "FOX") == 1.0, "a query that spells out the alias should score 1.0, whatever its case")
        check(firefox.matchScore(for: "zzz") == nil, "a query that matches neither the name nor the alias should not match")
        check(firefox.matchScore(for: "") == 1.0, "an empty query should match fully")

        let safari = item("Safari", alias: "web")
        check(safari.matchScore(for: "we") == score("we", "web"), "a query only the alias matches should take the alias's score")
        check(item("Safari").matchScore(for: "we") == nil, "an item without an alias should be judged by its name alone")
    }
}
