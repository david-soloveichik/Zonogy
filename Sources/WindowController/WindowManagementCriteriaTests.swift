import Foundation
import ApplicationServices

/// Guardrail tests for the pure evaluation of the window management criteria.
enum WindowManagementCriteriaTests {
    static func run() {
        typealias Facts = WindowManagementCriteria.Facts
        let standard = Facts(
            role: kAXWindowRole as String,
            subrole: kAXStandardWindowSubrole as String,
            title: "Document",
            isMinimized: false,
            isMovable: true,
            zoomButton: .present,
            height: 600
        )
        let dialog = kAXDialogSubrole as String

        func failing(_ facts: Facts, _ rule: ApplicationExceptionRule? = nil) -> [String] {
            WindowManagementCriteria.evaluate(facts, exceptions: rule).filter { !$0.passes }.map(\.criterion.rawValue)
        }
        func with(_ change: (inout Facts) -> Void) -> Facts {
            var facts = standard
            change(&facts)
            return facts
        }
        func rule(
            manageNonStandardWindows: Bool? = nil,
            disallowEmptyTitleWindows: Bool? = nil,
            excludedWindowTitles: [String]? = nil,
            ignoreZoomButtonRequirement: Bool? = nil,
            requireActiveZoomButton: Bool? = nil,
            ignoreHeightRequirement: Bool? = nil
        ) -> ApplicationExceptionRule {
            ApplicationExceptionRule(
                bundleIdentifier: "com.example.App",
                ignoreZoomButtonRequirement: ignoreZoomButtonRequirement,
                ignoreHeightRequirement: ignoreHeightRequirement,
                disallowEmptyTitleWindows: disallowEmptyTitleWindows,
                requireActiveZoomButton: requireActiveZoomButton,
                manageNonStandardWindows: manageNonStandardWindows,
                excludedWindowTitles: excludedWindowTitles
            )
        }

        // Every criterion is evaluated once, in the specification's order.
        check(WindowManagementCriteria.evaluate(standard, exceptions: nil).map(\.criterion)
               == [.role, .subrole, .title, .movable, .zoomButton, .height],
               "each criterion should be evaluated once, in order")
        check(failing(standard).isEmpty, "a standard window should meet every criterion")

        // Evaluation continues past the first failure: a tooltip fails four criteria.
        let tooltip = Facts(role: "AXHelpTag", subrole: nil, title: "", isMinimized: false,
                            isMovable: false, zoomButton: .none, height: 22)
        check(failing(tooltip) == ["role", "movable", "zoom button", "height"],
               "every failing criterion should be reported, not only the first")

        // Role and subrole: non-standard values fail unless the exception manages them.
        let premiere = with { $0.role = "AXUnknown"; $0.subrole = dialog }
        check(failing(premiere) == ["role", "subrole"], "a non-standard role and subrole should fail by default")
        check(failing(premiere, rule(manageNonStandardWindows: true)).isEmpty,
               "manageNonStandardWindows should accept a non-standard role and subrole")
        check(failing(with { $0.role = nil }, rule(manageNonStandardWindows: true)) == ["role"],
               "an unreadable role should fail even when managing non-standard windows")
        check(failing(with { $0.subrole = nil }).isEmpty, "a missing or unreadable subrole should pass")

        // A minimized window skips only the subrole check.
        let minimizedDialog = with { $0.subrole = dialog; $0.isMinimized = true }
        check(failing(minimizedDialog).isEmpty, "a minimized window should skip the subrole check")
        check(WindowManagementCriteria.evaluate(minimizedDialog, exceptions: nil)[1].note == .minimized,
               "a skipped subrole check should be noted")
        check(failing(with { $0.role = "AXUnknown"; $0.subrole = dialog; $0.isMinimized = true }) == ["role"],
               "a minimized window should still have its role checked")

        // So does a window of a hidden application.
        let hiddenDialog = with { $0.subrole = dialog; $0.isApplicationHidden = true }
        check(failing(hiddenDialog).isEmpty, "a hidden application's window should skip the subrole check")
        check(WindowManagementCriteria.evaluate(hiddenDialog, exceptions: nil)[1].note == .hidden,
               "a subrole check skipped for a hidden application should be noted")
        check(failing(with { $0.subrole = dialog; $0.isApplicationHidden = true; $0.zoomButton = .none }) == ["zoom button"],
               "a hidden application's window should still meet the other criteria")

        // Title: empty titles pass unless disallowed; excluded titles fail.
        check(failing(with { $0.title = "" }).isEmpty, "an empty title should pass by default")
        check(failing(with { $0.title = "" }, rule(disallowEmptyTitleWindows: true)) == ["title"],
               "disallowEmptyTitleWindows should fail an empty title")
        check(failing(standard, rule(excludedWindowTitles: ["Document"])) == ["title"],
               "an excluded title should fail")
        check(failing(standard, rule(excludedWindowTitles: ["Other"])).isEmpty,
               "a title that is not excluded should pass")

        check(failing(with { $0.isMovable = false }) == ["movable"], "an unmovable window should fail")

        // Zoom button: a missing one fails unless ignored; a disabled one fails where an enabled one
        // is required.
        check(failing(with { $0.zoomButton = .none }) == ["zoom button"], "a missing zoom button should fail")
        check(failing(with { $0.zoomButton = .none }, rule(ignoreZoomButtonRequirement: true)).isEmpty,
               "ignoreZoomButtonRequirement should accept a missing zoom button")
        check(failing(with { $0.zoomButton = .disabled }, rule(requireActiveZoomButton: true)) == ["zoom button"],
               "a disabled zoom button should fail where an enabled one is required")
        check(failing(with { $0.zoomButton = .disabled }).isEmpty,
               "a disabled zoom button should pass where an enabled one is not required")

        // Height: below the minimum fails unless ignored; unreadable always fails.
        check(failing(with { $0.height = 249 }) == ["height"], "a window below the minimum height should fail")
        check(failing(with { $0.height = 250 }).isEmpty, "a window at the minimum height should pass")
        check(failing(with { $0.height = 249 }, rule(ignoreHeightRequirement: true)).isEmpty,
               "ignoreHeightRequirement should accept a short window")
        check(failing(with { $0.height = nil }, rule(ignoreHeightRequirement: true)) == ["height"],
               "an unreadable height should fail even when the height requirement is ignored")
        check(failing(with { $0.height = .nan }) == ["height"], "a height that is not a number should fail")

        // An exception change fails only the criteria it turns from passing to failing: one the
        // window fails either way (it changed since it was checked) does not count.
        let short = with { $0.height = 200 }
        check(WindowManagementCriteria.failedByChange(short, from: rule(ignoreHeightRequirement: true), to: nil) == [.height],
               "dropping ignoreHeightRequirement should fail a short window")
        check(WindowManagementCriteria.failedByChange(short, from: nil, to: rule(excludedWindowTitles: ["Document"])) == [.title],
               "excluding a short window's title should fail only its title")
        check(WindowManagementCriteria.failedByChange(short, from: nil, to: rule(disallowEmptyTitleWindows: true)).isEmpty,
               "a change that fails no criterion should not count one the window already fails")
        check(WindowManagementCriteria.failedByChange(with { $0.zoomButton = .disabled }, from: nil, to: rule(requireActiveZoomButton: true)) == [.zoomButton],
               "requiring an enabled zoom button should fail a disabled one")
    }
}
