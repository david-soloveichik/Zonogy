import ApplicationServices
import Foundation

/// Zonogy's window management criteria (see "Window Management Criteria" in SPECIFICATION.md),
/// evaluated purely from what was read about a window. Every criterion is evaluated, even after
/// one fails, so the log can show each outcome.
enum WindowManagementCriteria {
    /// What Zonogy reads about a window to check it against the criteria.
    struct Facts {
        /// Nil when the role cannot be read.
        var role: String?
        /// Nil when the window has no subrole or it cannot be read.
        var subrole: String?
        /// Empty when the window has no title or it cannot be read.
        var title: String
        var isMinimized: Bool
        var isMovable: Bool
        var zoomButton: ZoomButton
        /// Nil when the size cannot be read.
        var height: CGFloat?
        var isApplicationHidden = false
    }

    enum ZoomButton {
        case none
        case present
        /// Grayed out. Read only for applications whose exception requires an enabled zoom button.
        case disabled
    }

    /// The criteria, in the specification's order. The raw value names a criterion in the log.
    enum Criterion: String {
        case role, subrole, title, movable
        case zoomButton = "zoom button"
        case height
    }

    /// What decided an outcome other than the value alone. The raw value names it in the log.
    enum Note: String {
        /// An exception setting, which let the value pass or excluded it.
        case exception
        /// The exception's excluded window titles.
        case excluded
        /// For the subrole: a minimized window, or a hidden application, which is not checked.
        case minimized, hidden
    }

    /// One criterion's outcome: the value read and whether it passes.
    struct Outcome: Equatable {
        let criterion: Criterion
        let value: String
        let passes: Bool
        var note: Note?
    }

    static let minimumHeight: CGFloat = 250

    static func evaluate(_ facts: Facts, exceptions rule: ApplicationExceptionRule?) -> [Outcome] {
        let managesNonStandard = rule?.manageNonStandardWindows == true

        // An unreadable role fails even for an exception that manages non-standard windows, so a
        // failed read cannot widen the criteria.
        let role: Outcome
        if let value = facts.role {
            let isStandard = value == kAXWindowRole as String
            role = Outcome(
                criterion: .role,
                value: value,
                passes: isStandard || managesNonStandard,
                note: !isStandard && managesNonStandard ? .exception : nil
            )
        } else {
            role = Outcome(criterion: .role, value: "unreadable", passes: false)
        }

        // Some applications report AXDialog for minimized windows, and for any window while they
        // are hidden, so the subrole of those is not checked. A missing or unreadable subrole passes.
        let isStandardSubrole = facts.subrole.map { $0 == kAXStandardWindowSubrole as String } ?? true
        let subroleNote: Note? = isStandardSubrole ? nil
            : facts.isMinimized ? .minimized
            : facts.isApplicationHidden ? .hidden
            : managesNonStandard ? .exception : nil
        let subrole = Outcome(
            criterion: .subrole,
            value: facts.subrole ?? "none",
            passes: isStandardSubrole || subroleNote != nil,
            note: subroleNote
        )

        let title: Outcome
        if facts.title.isEmpty {
            let isDisallowed = rule?.disallowEmptyTitleWindows == true
            title = Outcome(criterion: .title, value: "empty", passes: !isDisallowed, note: isDisallowed ? .exception : nil)
        } else {
            let isExcluded = rule?.excludedWindowTitles?.contains(facts.title) == true
            title = Outcome(criterion: .title, value: "\(private: facts.title)", passes: !isExcluded, note: isExcluded ? .excluded : nil)
        }

        let movable = Outcome(criterion: .movable, value: facts.isMovable ? "yes" : "no", passes: facts.isMovable)

        let zoomButton: Outcome
        switch facts.zoomButton {
        case .present:
            zoomButton = Outcome(criterion: .zoomButton, value: "present", passes: true)
        case .none:
            let isIgnored = rule?.ignoreZoomButtonRequirement == true
            zoomButton = Outcome(criterion: .zoomButton, value: "none", passes: isIgnored, note: isIgnored ? .exception : nil)
        case .disabled:
            let isRequired = rule?.requireActiveZoomButton == true
            zoomButton = Outcome(criterion: .zoomButton, value: "disabled", passes: !isRequired, note: isRequired ? .exception : nil)
        }

        // An unreadable height fails even for an exception that ignores the height requirement.
        let height: Outcome
        if let value = facts.height {
            let isTallEnough = value >= minimumHeight
            let isIgnored = !isTallEnough && rule?.ignoreHeightRequirement == true
            height = Outcome(
                criterion: .height,
                // Not Int(value): an application can report a height that is not a finite number.
                value: String(format: "%g", Double(value)),
                passes: isTallEnough || isIgnored,
                note: isIgnored ? .exception : nil
            )
        } else {
            height = Outcome(criterion: .height, value: "unreadable", passes: false)
        }

        return [role, subrole, title, movable, zoomButton, height]
    }

    /// The criteria that changing the window's exceptions from `previous` to `rule` makes it fail:
    /// those it passes with `previous` and fails with `rule`. A criterion it fails either way, having
    /// changed since it was checked, is not one.
    static func failedByChange(
        _ facts: Facts,
        from previous: ApplicationExceptionRule?,
        to rule: ApplicationExceptionRule?
    ) -> [Criterion] {
        zip(evaluate(facts, exceptions: previous), evaluate(facts, exceptions: rule))
            .filter { $0.passes && !$1.passes }
            .map(\.1.criterion)
    }

    /// The outcomes in one log line, such as `role AXWindow ✓, subrole AXDialog ✓ (minimized), …`.
    static func logDescription(_ outcomes: [Outcome]) -> String {
        outcomes.map { outcome in
            let note = outcome.note.map { " (\($0.rawValue))" } ?? ""
            return "\(outcome.criterion.rawValue) \(outcome.value) \(outcome.passes ? "✓" : "✗")\(note)"
        }.joined(separator: ", ")
    }
}
