import Foundation

/// Guardrails for the rows, editor sections and saved entries in Preferences > Exceptions.
enum ExceptionsPreferencesEntryTests {
    static func run() {
        do {
            var rule = ApplicationExceptionRule(bundleIdentifier: "com.example.editor")
            func counts() -> [Int] {
                ExceptionOption.Section.allCases.map { $0.enabledCount(in: rule) }
            }

            check(counts() == [0, 0, 0], "a new entry should open with every section collapsed")
            rule.hasMainWindow = false
            rule.excludedWindowTitles = []
            check(counts() == [0, 0, 0], "an unchecked setting and an empty list should leave sections closed")
            rule.excludedWindowTitles = ["", " "]
            check(counts() == [0, 0, 0], "blank items between commas should not count as excluded titles")
            rule.excludedWindowTitles = ["Settings", "Updater"]
            check(counts() == [0, 1, 0], "excluded titles alone should open Window exclusions and count as one setting")
            rule.disallowEmptyTitleWindows = true
            rule.hasMainWindow = true
            rule.snapToZoneOnSelfResize = true
            rule.manageNonStandardWindows = true
            check(counts() == [2, 2, 1], "each section should count only its own settings")
            rule.excludedWindowTitles = nil
            check(counts() == [2, 1, 1], "disallowing empty titles should keep Window exclusions open on its own")
        }

        do {
            let entries = ExceptionsPreferencesEntry.buildEntries(
                rules: [
                    ApplicationExceptionRule(bundleIdentifier: "com.example.rule", hasMainWindow: true)
                ],
                ignoredBundleIdentifiers: ["com.example.ignored", "com.example.rule"]
            )

            check(entries.count == 2, "should include existing rules plus ignored-only apps")
            check(entries[0].bundleIdentifier == "com.example.ignored", "entries should be sorted by bundle identifier for display")
            check(entries[0].persistedRule == nil, "ignored-only entry should not invent an empty persisted rule")
            check(entries[1].bundleIdentifier == "com.example.rule", "rule-backed entry should still be present after sorting")
            check(entries[1].isIgnored == true, "rule-backed entry should reflect ignored state")
        }

        do {
            let entries = ExceptionsPreferencesEntry.buildEntries(
                rules: [
                    ApplicationExceptionRule(bundleIdentifier: "com.example.zed"),
                    ApplicationExceptionRule(bundleIdentifier: "com.example.alpha")
                ],
                ignoredBundleIdentifiers: ["com.example.middle"]
            )

            check(
                entries.map(\.bundleIdentifier) == ["com.example.alpha", "com.example.middle", "com.example.zed"],
                "loaded entries should interleave rule-backed and ignored-only bundles in one alphabetical list"
            )
        }

        do {
            let entries = [
                ExceptionsPreferencesEntry(rule: ApplicationExceptionRule(bundleIdentifier: "com.example.empty")),
                ExceptionsPreferencesEntry(rule: ApplicationExceptionRule(bundleIdentifier: "com.example.ignored"), isIgnored: true),
                ExceptionsPreferencesEntry(
                    rule: ApplicationExceptionRule(
                        bundleIdentifier: "com.example.both",
                        ignoreHeightRequirement: true
                    ),
                    isIgnored: true
                ),
            ]

            let persisted = ExceptionsPreferencesEntry.splitForPersistence(entries)
            check(
                persisted.ignoredBundleIdentifiers == ["com.example.ignored", "com.example.both"],
                "ignored bundle identifiers should round-trip in entry order"
            )
            check(
                persisted.rules.map(\.bundleIdentifier) == ["com.example.empty", "com.example.both"],
                "persistence should keep a non-ignored entry's empty rule but create none for an ignored entry"
            )
        }

        do {
            // Un-ignoring an ignore-only entry under an ignored pattern keeps it, as an empty rule that
            // still takes precedence over the pattern
            var entries = ExceptionsPreferencesEntry.buildEntries(
                rules: [],
                ignoredBundleIdentifiers: ["com.example.*", "com.example.editor"]
            )
            if let row = entries.firstIndex(where: { $0.bundleIdentifier == "com.example.editor" }) {
                entries[row].isIgnored = false
            }
            let persisted = ExceptionsPreferencesEntry.splitForPersistence(entries)
            check(persisted.ignoredBundleIdentifiers == ["com.example.*"], "only the pattern should stay ignored")
            check(persisted.rules.map(\.bundleIdentifier) == ["com.example.editor"], "the un-ignored entry should persist as an empty rule")

            let policy = ApplicationExceptionPolicy(
                rules: persisted.rules,
                ignoredBundleIdentifiers: persisted.ignoredBundleIdentifiers
            )
            check(!policy.ignoresApplication(forBundleIdentifier: "com.example.editor"), "the un-ignored app should no longer be ignored")
            check(policy.ignoresApplication(forBundleIdentifier: "com.example.other"), "the pattern should still ignore other apps")
        }

        do {
            let summary = ExceptionsPreferencesEntry(
                rule: ApplicationExceptionRule(
                    bundleIdentifier: "com.example.summary",
                    hasMainWindow: true,
                    excludedWindowTitles: ["Preferences"]
                ),
                isIgnored: true
            ).summary

            check(summary == "ignored, preferMain, excl:1", "summary should surface ignored state first")
        }
    }
}
