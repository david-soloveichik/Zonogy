import Foundation
import ApplicationServices

/// Guardrail tests for the pure evaluation of the window management criteria.
enum WindowManagementCriteriaTests {
    @discardableResult
    static func run() -> Bool {
        var allPassed = true

        func assert(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() {
                print("WindowManagementCriteriaTests: \(message)")
                allPassed = false
            }
        }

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
            WindowManagementCriteria.evaluate(facts, exceptions: rule).filter { !$0.passes }.map(\.criterion)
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
            ignoreHeightRequirement: Bool? = nil
        ) -> ApplicationExceptionRule {
            ApplicationExceptionRule(
                bundleIdentifier: "com.example.App",
                ignoreZoomButtonRequirement: ignoreZoomButtonRequirement,
                ignoreHeightRequirement: ignoreHeightRequirement,
                disallowEmptyTitleWindows: disallowEmptyTitleWindows,
                manageNonStandardWindows: manageNonStandardWindows,
                excludedWindowTitles: excludedWindowTitles
            )
        }

        // Every criterion is evaluated once, in the specification's order.
        assert(WindowManagementCriteria.evaluate(standard, exceptions: nil).map(\.criterion)
               == ["role", "subrole", "title", "movable", "zoom button", "height"],
               "each criterion should be evaluated once, in order")
        assert(failing(standard).isEmpty, "a standard window should meet every criterion")

        // Evaluation continues past the first failure: a tooltip fails four criteria.
        let tooltip = Facts(role: "AXHelpTag", subrole: nil, title: "", isMinimized: false,
                            isMovable: false, zoomButton: .none, height: 22)
        assert(failing(tooltip) == ["role", "movable", "zoom button", "height"],
               "every failing criterion should be reported, not only the first")

        // Role and subrole: non-standard values fail unless the exception manages them.
        let premiere = with { $0.role = "AXUnknown"; $0.subrole = dialog }
        assert(failing(premiere) == ["role", "subrole"], "a non-standard role and subrole should fail by default")
        assert(failing(premiere, rule(manageNonStandardWindows: true)).isEmpty,
               "manageNonStandardWindows should accept a non-standard role and subrole")
        assert(failing(with { $0.role = nil }, rule(manageNonStandardWindows: true)) == ["role"],
               "an unreadable role should fail even when managing non-standard windows")
        assert(failing(with { $0.subrole = nil }).isEmpty, "a missing or unreadable subrole should pass")

        // A minimized window skips only the subrole check.
        let minimizedDialog = with { $0.subrole = dialog; $0.isMinimized = true }
        assert(failing(minimizedDialog).isEmpty, "a minimized window should skip the subrole check")
        assert(WindowManagementCriteria.evaluate(minimizedDialog, exceptions: nil)[1].note == "minimized",
               "a skipped subrole check should be noted")
        assert(failing(with { $0.role = "AXUnknown"; $0.subrole = dialog; $0.isMinimized = true }) == ["role"],
               "a minimized window should still have its role checked")

        // Title: empty titles pass unless disallowed; excluded titles fail.
        assert(failing(with { $0.title = "" }).isEmpty, "an empty title should pass by default")
        assert(failing(with { $0.title = "" }, rule(disallowEmptyTitleWindows: true)) == ["title"],
               "disallowEmptyTitleWindows should fail an empty title")
        assert(failing(standard, rule(excludedWindowTitles: ["Document"])) == ["title"],
               "an excluded title should fail")
        assert(failing(standard, rule(excludedWindowTitles: ["Other"])).isEmpty,
               "a title that is not excluded should pass")

        assert(failing(with { $0.isMovable = false }) == ["movable"], "an unmovable window should fail")

        // Zoom button: a missing one fails unless ignored; a disabled one fails.
        assert(failing(with { $0.zoomButton = .none }) == ["zoom button"], "a missing zoom button should fail")
        assert(failing(with { $0.zoomButton = .none }, rule(ignoreZoomButtonRequirement: true)).isEmpty,
               "ignoreZoomButtonRequirement should accept a missing zoom button")
        assert(failing(with { $0.zoomButton = .disabled }) == ["zoom button"], "a disabled zoom button should fail")

        // Height: below the minimum fails unless ignored; unreadable always fails.
        assert(failing(with { $0.height = 249 }) == ["height"], "a window below the minimum height should fail")
        assert(failing(with { $0.height = 250 }).isEmpty, "a window at the minimum height should pass")
        assert(failing(with { $0.height = 249 }, rule(ignoreHeightRequirement: true)).isEmpty,
               "ignoreHeightRequirement should accept a short window")
        assert(failing(with { $0.height = nil }, rule(ignoreHeightRequirement: true)) == ["height"],
               "an unreadable height should fail even when the height requirement is ignored")
        assert(failing(with { $0.height = .nan }) == ["height"], "a height that is not a number should fail")

        if allPassed {
            print("WindowManagementCriteriaTests: all tests passed")
        }
        return allPassed
    }
}
