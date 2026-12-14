import AppKit
import ApplicationServices

/// Guardrail tests for the Inspect Frontmost Window diagnosis: the checks it lists, the changes it
/// offers, and that its entry lets the window be managed.
enum WindowManagementDiagnosisTests {
    static func run() {
        typealias Facts = WindowManagementCriteria.Facts
        typealias Change = WindowManagementDiagnosis.Change
        let app = "com.example.App"
        let standard = Facts(
            role: kAXWindowRole as String,
            subrole: kAXStandardWindowSubrole as String,
            title: "Document",
            isMinimized: false,
            isMovable: true,
            zoomButton: .present,
            height: 600
        )
        func with(_ change: (inout Facts) -> Void) -> Facts {
            var facts = standard
            change(&facts)
            return facts
        }
        func diagnose(
            _ window: Facts,
            policy: NSApplication.ActivationPolicy = .regular,
            _ entries: [ExceptionsPreferencesEntry] = []
        ) -> WindowManagementDiagnosis {
            WindowManagementDiagnosis(
                appName: "App", bundleIdentifier: app, activationPolicy: policy, window: window, entries: entries
            )
        }
        func failing(_ diagnosis: WindowManagementDiagnosis) -> [String] {
            diagnosis.checks.filter { !$0.passes }.map(\.text)
        }
        // Whether the diagnosis's entry lets Zonogy manage the window: it passes the application
        // checks and every criterion.
        func manages(_ diagnosis: WindowManagementDiagnosis, _ window: Facts, policy: NSApplication.ActivationPolicy = .regular) -> Bool {
            guard let entry = diagnosis.fixedEntry else { return false }
            return !entry.isIgnored
                && (policy == .regular || entry.rule.ignoreActivationPolicy == true)
                && WindowManagementCriteria.evaluate(window, exceptions: entry.rule).allSatisfy(\.passes)
        }

        let passing = diagnose(standard)
        check(passing.passesEveryCheck && passing.fixedEntry == nil && passing.changes.isEmpty,
               "a window that passes every check needs no exception")
        check(passing.checks.map(\.text) == [
            "Ignored: no", "Activation policy: regular", "Role: AXWindow", "Subrole: AXStandardWindow",
            "Title: “Document”", "Movable: yes", "Zoom button: present", "Height: 600 points",
        ], "every application check and criterion should be listed with its value, in order")
        check(passing.currentEntryDescription == "none", "an app without an entry should say so")

        // Each failing criterion says what it must be and has the change that lifts it.
        let palette = with { $0.zoomButton = .none; $0.height = 180 }
        let paletteDiagnosis = diagnose(palette)
        check(failing(paletteDiagnosis) == ["Zoom button: none, must be present", "Height: 180 points, must be at least 250"],
               "failing criteria should say what they must be")
        check(paletteDiagnosis.changes == [.ignoreZoomButtonRequirement, .ignoreHeightRequirement],
               "each failing criterion should turn on its setting")
        check(manages(paletteDiagnosis, palette), "the offered entry should let the palette be managed")
        check(paletteDiagnosis.fixedEntry?.bundleIdentifier == app, "the offered entry should be the app's own")
        check(paletteDiagnosis.changesIntroduction.hasPrefix("Add Exception adds an entry for \(app)"),
               "an app without an entry should get a new one")
        check(Change.ignoreZoomButtonRequirement.sentence(appName: "App")
               == "Turn on “Ignore zoom button requirement” (zoom). Zonogy then also manages App windows without a zoom button.",
               "a change should name its setting as the Exceptions editor does and say what it lets Zonogy do")

        // A non-standard role and subrole are two failing checks lifted by one change.
        let premiere = with { $0.role = "AXUnknown"; $0.subrole = kAXDialogSubrole as String }
        let premiereDiagnosis = diagnose(premiere)
        check(failing(premiereDiagnosis).count == 2 && premiereDiagnosis.changes == [.manageNonStandardWindows],
               "a non-standard role and subrole should share one change")
        check(manages(premiereDiagnosis, premiere), "the offered entry should let a non-standard window be managed")

        // No exception moves an unmovable window or reads what can't be read.
        let unfixable = [with { $0.isMovable = false; $0.zoomButton = .none }, with { $0.role = nil }, with { $0.height = nil }]
        for window in unfixable {
            let diagnosis = diagnose(window)
            check(diagnosis.fixedEntry == nil
                   && diagnosis.checks.contains { !$0.passes && $0.change == nil && $0.text.hasSuffix("(no exception can change this)") },
                   "a failing check no exception lifts should say so and leave nothing to add")
        }

        // An application that isn't regular needs its activation policy ignored.
        let accessory = diagnose(standard, policy: .accessory)
        check(failing(accessory) == ["Activation policy: accessory, must be regular"]
               && accessory.changes == [.ignoreActivationPolicy]
               && manages(accessory, standard, policy: .accessory),
               "an app that isn't regular should have its activation policy ignored")

        // The app's own exclusions are undone, keeping the excluded titles and exclusions the window
        // doesn't fail.
        let excluding = ExceptionsPreferencesEntry(
            rule: ApplicationExceptionRule(
                bundleIdentifier: app,
                disallowEmptyTitleWindows: true,
                requireActiveZoomButton: true,
                excludedWindowTitles: ["Document", "Other"]
            ),
            isIgnored: true
        )
        let disabledZoom = with { $0.zoomButton = .disabled }
        let undone = diagnose(disabledZoom, [excluding])
        check(failing(undone) == [
            "Ignored: yes, by “Ignore this application altogether”",
            "Title: “Document”, excluded by “Excluded window titles”",
            "Zoom button: disabled, excluded by “Require active zoom button”",
        ], "each exclusion should be named by the setting that excludes the window")
        check(undone.changes == [.stopIgnoring, .unexcludeTitle("Document"), .allowDisabledZoomButton]
               && undone.changes.allSatisfy(\.undoesExclusion),
               "an ignored app, an excluded title, and a required active zoom button should be undone")
        check(undone.fixedEntry?.rule.excludedWindowTitles == ["Other"], "other excluded titles should stay")
        check(undone.fixedEntry?.rule.disallowEmptyTitleWindows == true, "exclusions the window passes should stay")
        check(manages(undone, disabledZoom), "the offered entry should let the excluded window be managed")
        check(undone.changesIntroduction.hasPrefix("Add Exception changes this entry"), "an app's own entry should be changed")
        check(undone.currentEntryDescription == "\(app) (ignored, noEmpty, activeZoom, excl:2)",
               "the app's entry should be listed with its short names")
        check(Change.allowDisabledZoomButton.sentence(appName: "App")
               == "Undo an exclusion: turn off “Require active zoom button” (activeZoom). Zonogy then also manages App windows whose zoom button is disabled.",
               "a change that undoes an exclusion should say so")

        let untitled = with { $0.title = "" }
        let untitledDiagnosis = diagnose(untitled, [excluding])
        check(untitledDiagnosis.changes == [.stopIgnoring, .allowEmptyTitles] && manages(untitledDiagnosis, untitled),
               "an empty title should have empty titles allowed again")

        // An app covered by a pattern gets its own entry with the pattern's settings; its own entry
        // takes precedence over the pattern.
        let pattern = ExceptionsPreferencesEntry(
            rule: ApplicationExceptionRule(bundleIdentifier: "com.example.*", ignoreHeightRequirement: true, snapToZoneOnSelfResize: true)
        )
        let patterned = diagnose(palette, [pattern])
        check(patterned.fixedEntry?.bundleIdentifier == app && patterned.fixedEntry?.rule.snapToZoneOnSelfResize == true,
               "an app covered by a pattern should get its own entry with the pattern's settings")
        check(patterned.changes == [.ignoreZoomButtonRequirement]
               && patterned.checks.contains { $0.passes && $0.text == "Height: 180 points, allowed by “Ignore height requirement”" },
               "a pattern's settings should count as the app's")
        check(patterned.currentEntryDescription == "com.example.* (snap, height)"
               && patterned.changesIntroduction.contains("with the settings of com.example.*"),
               "the pattern the app follows should be named")
        let own = ExceptionsPreferencesEntry(rule: ApplicationExceptionRule(bundleIdentifier: app))
        check(diagnose(palette, [pattern, own]).changes == [.ignoreZoomButtonRequirement, .ignoreHeightRequirement],
               "the app's own entry should take precedence over a pattern")
    }
}
