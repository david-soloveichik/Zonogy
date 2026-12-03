import Foundation

/// Lightweight runtime assertions for ApplicationExceptionPolicy lookup, bundle identifier patterns included.
enum ApplicationExceptionPolicyTests {
    static func run() {
        do {
            let bundleA = "com.example.a"
            let bundleB = "com.example.b"
            let bundleC = "com.example.c"

            let bundleD = "com.example.d"
            let bundleE = "com.example.e"
            let bundleF = "com.example.f"
            let bundleG = "com.example.g"

            let rules: [ApplicationExceptionRule] = [
                ApplicationExceptionRule(bundleIdentifier: bundleA, ignoreActivationPolicy: true),
                ApplicationExceptionRule(bundleIdentifier: bundleA, ignoreActivationPolicy: false), // last wins
                ApplicationExceptionRule(bundleIdentifier: bundleB, disallowEmptyTitleWindows: true, excludedWindowTitles: ["Hidden"]),
                ApplicationExceptionRule(bundleIdentifier: bundleC, treatAXUnknownFullWidthAsFullScreen: true),
                ApplicationExceptionRule(bundleIdentifier: bundleD, requireActiveZoomButton: true),
                ApplicationExceptionRule(bundleIdentifier: bundleE, disableMouseGestures: true),
                ApplicationExceptionRule(bundleIdentifier: bundleF, doNotResizeWidth: true),
                ApplicationExceptionRule(bundleIdentifier: bundleG, manageNonStandardWindows: true),
            ]

            let policy = ApplicationExceptionPolicy(rules: rules)

            check(policy.ignoresActivationPolicy(forBundleIdentifier: bundleA) == false, "last rule for a bundle should win")
            check(policy.ignoresActivationPolicy(forBundleIdentifier: "com.unknown") == false, "unknown bundle should use defaults")
            check(policy.rule(forBundleIdentifier: bundleB)?.disallowEmptyTitleWindows == true, "should honor per-bundle empty title preference")
            check(policy.rule(forBundleIdentifier: bundleB)?.excludedWindowTitles == ["Hidden"], "should return excluded titles list")
            check(policy.rule(forBundleIdentifier: "com.unknown") == nil, "unknown bundle should have no rule")
            check(policy.treatsAXUnknownFullWidthAsFullScreen(forBundleIdentifier: bundleC) == true, "should honor per-bundle AXUnknown full-screen preference")
            check(policy.treatsAXUnknownFullWidthAsFullScreen(forBundleIdentifier: "com.unknown") == false, "unknown bundle should default AXUnknown full-screen preference to false")
            check(policy.rule(forBundleIdentifier: bundleD)?.requireActiveZoomButton == true, "should honor per-bundle requireActiveZoomButton preference")
            check(policy.disablesMouseGestures(forBundleIdentifier: bundleE) == true, "should honor per-bundle mouse-gesture preference")
            check(policy.disablesMouseGestures(forBundleIdentifier: "com.unknown") == false, "unknown bundle should default mouse-gesture preference to false")
            check(policy.doesNotResizeWidth(forBundleIdentifier: bundleF) == true, "should honor per-bundle width-resize exception")
            check(policy.doesNotResizeWidth(forBundleIdentifier: "com.unknown") == false, "unknown bundle should default width-resize exception to false")
            check(policy.rule(forBundleIdentifier: bundleG)?.manageNonStandardWindows == true, "should honor per-bundle non-standard window exception")
        }

        do {
            // Patterns: each app follows only its most specific entry, whether it is ignored included
            let policy = ApplicationExceptionPolicy(
                rules: [
                    ApplicationExceptionRule(bundleIdentifier: "com.adobe.*", hasMainWindow: true),
                    ApplicationExceptionRule(bundleIdentifier: "com.adobe.PremierePro*", manageNonStandardWindows: true),
                    ApplicationExceptionRule(bundleIdentifier: "com.adobe.PremierePro.26", doNotResizeWidth: true),
                    ApplicationExceptionRule(bundleIdentifier: "com.adobe.illustrator", ignoreZoomButtonRequirement: true),
                    ApplicationExceptionRule(bundleIdentifier: "com.ignored.kept", ignoreHeightRequirement: true),
                ],
                ignoredBundleIdentifiers: ["com.ignored.*", "com.adobe.illustrator"]
            )

            check(policy.rule(forBundleIdentifier: "com.adobe.PremierePro.27")?.manageNonStandardWindows == true, "a pattern should match bundle identifiers that start with its prefix")
            check(!policy.hasMainWindow(forBundleIdentifier: "com.adobe.PremierePro.27"), "the longer pattern should win, without merging the shorter one's settings")
            check(policy.hasMainWindow(forBundleIdentifier: "com.adobe.Photoshop"), "the shorter pattern should still cover apps the longer one doesn't")
            check(!policy.hasMainWindow(forBundleIdentifier: "com.adobe"), "a pattern should not match a bundle identifier shorter than its prefix")
            check(
                policy.doesNotResizeWidth(forBundleIdentifier: "com.adobe.PremierePro.26")
                    && policy.rule(forBundleIdentifier: "com.adobe.PremierePro.26")?.manageNonStandardWindows != true,
                "an exact entry should win over patterns"
            )
            check(policy.ignoresApplication(forBundleIdentifier: "com.ignored.other"), "an ignored pattern should ignore the apps it matches")
            check(!policy.ignoresApplication(forBundleIdentifier: "com.ignored.kept"), "a more specific entry should exempt an app from an ignored pattern")
            check(policy.rule(forBundleIdentifier: "com.ignored.kept")?.ignoreHeightRequirement == true, "the exempting entry's own settings should apply")
            check(policy.ignoresApplication(forBundleIdentifier: "com.adobe.illustrator"), "an exact entry can be both ignored and carry a rule")
            check(!policy.ignoresApplication(forBundleIdentifier: "com.adobe.Photoshop"), "a rule-only pattern should not ignore apps")
        }
    }
}
