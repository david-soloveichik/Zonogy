import AppKit
import ApplicationServices

/// Why Zonogy doesn't manage a window, for the menu bar's Manage Frontmost Window command: each
/// check Zonogy makes of the window and its application, and the changes to the application's
/// Exceptions entry that would let Zonogy manage it. Decided purely from what was read about the
/// window and its application, and from the Exceptions entries.
struct WindowManagementDiagnosis {
    /// A change to an application's Exceptions entry that lifts a failing check.
    enum Change: Equatable {
        case manageNonStandardWindows
        case ignoreZoomButtonRequirement
        case ignoreHeightRequirement
        case ignoreActivationPolicy
        // The rest undo one of the application's exclusions.
        case stopIgnoring
        case allowEmptyTitles
        case allowDisabledZoomButton
        case unexcludeTitle(String)

        var undoesExclusion: Bool {
            switch self {
            case .manageNonStandardWindows, .ignoreZoomButtonRequirement, .ignoreHeightRequirement, .ignoreActivationPolicy:
                false
            case .stopIgnoring, .allowEmptyTitles, .allowDisabledZoomButton, .unexcludeTitle:
                true
            }
        }

        /// The on/off setting the change turns on, or off when it undoes an exclusion; nil for the
        /// two exceptions that aren't on/off settings.
        private var setting: WritableKeyPath<ApplicationExceptionRule, Bool?>? {
            switch self {
            case .manageNonStandardWindows: \.manageNonStandardWindows
            case .ignoreZoomButtonRequirement: \.ignoreZoomButtonRequirement
            case .ignoreHeightRequirement: \.ignoreHeightRequirement
            case .ignoreActivationPolicy: \.ignoreActivationPolicy
            case .allowEmptyTitles: \.disallowEmptyTitleWindows
            case .allowDisabledZoomButton: \.requireActiveZoomButton
            case .stopIgnoring, .unexcludeTitle: nil
            }
        }

        func apply(to entry: inout ExceptionsPreferencesEntry) {
            if let setting {
                // Unchecked settings are stored as nil, as the Exceptions editor stores them.
                entry.rule[keyPath: setting] = undoesExclusion ? nil : true
            } else if case .unexcludeTitle(let title) = self {
                let titles = entry.rule.excludedWindowTitles?.filter { $0 != title } ?? []
                entry.rule.excludedWindowTitles = titles.isEmpty ? nil : titles
            } else {
                entry.isIgnored = false
            }
        }

        /// The change in the Exceptions editor's terms, then what it lets Zonogy do.
        func sentence(appName: String) -> String {
            let action = switch self {
            case .unexcludeTitle(let title): "Undo an exclusion: remove “\(title)” from \(name)."
            default: undoesExclusion ? "Undo an exclusion: turn off \(name)." : "Turn on \(name)."
            }
            let effect = switch self {
            case .manageNonStandardWindows: "also manages \(appName) windows with a non-standard role or subrole"
            case .ignoreZoomButtonRequirement: "also manages \(appName) windows without a zoom button"
            case .ignoreHeightRequirement:
                "also manages \(appName) windows shorter than \(Int(WindowManagementCriteria.minimumHeight)) points"
            case .ignoreActivationPolicy: "manages \(appName) windows although its activation policy isn't regular"
            case .stopIgnoring: "stops ignoring \(appName)"
            case .allowEmptyTitles: "also manages \(appName) windows without a title"
            case .allowDisabledZoomButton: "also manages \(appName) windows whose zoom button is disabled"
            case .unexcludeTitle: "also manages \(appName) windows with this title"
            }
            return "\(action) Zonogy then \(effect)."
        }

        /// The exception as the Exceptions editor names it, with the short name its table shows.
        private var name: String {
            switch self {
            case .stopIgnoring:
                return "“\(ExceptionOption.ignoredTitle)” (\(ExceptionOption.ignoredShortName))"
            case .unexcludeTitle:
                return "“\(ExceptionOption.excludedTitlesTitle)” (\(ExceptionOption.excludedTitlesShortName))"
            default:
                let option = setting.flatMap(ExceptionOption.option(for:))
                return "“\(option?.title ?? "")” (\(option?.shortName ?? ""))"
            }
        }
    }

    /// One check Zonogy makes of the window or its application.
    struct Check: Equatable {
        /// What Zonogy found, such as "Height: 180 points, must be at least 250".
        let text: String
        let passes: Bool
        /// For a failing check, the change that lifts it; nil when no exception can.
        let change: Change?
    }

    let appName: String
    let bundleIdentifier: String
    /// The entry the application follows now: its own, a pattern's, or none.
    let currentEntry: ExceptionsPreferencesEntry?
    /// The application's checks, then the window management criteria, in order.
    let checks: [Check]
    /// Each change once, in the order of the checks it lifts.
    let changes: [Change]
    /// The application's own entry with every change made; nil when every check passes or a failing
    /// check can't be lifted.
    let fixedEntry: ExceptionsPreferencesEntry?

    init(
        appName: String,
        bundleIdentifier: String,
        activationPolicy: NSApplication.ActivationPolicy,
        window: WindowManagementCriteria.Facts,
        entries: [ExceptionsPreferencesEntry]
    ) {
        let currentEntry = ExceptionsPreferencesEntry.entry(appliedTo: bundleIdentifier, in: entries)
        let rule = currentEntry?.rule

        var checks: [Check] = []
        func add(_ text: String, passes: Bool, change: Change? = nil) {
            let text = passes || change != nil ? text : "\(text) (no exception can change this)"
            checks.append(Check(text: text, passes: passes, change: passes ? nil : change))
        }
        func quoted(_ setting: WritableKeyPath<ApplicationExceptionRule, Bool?>) -> String {
            "“\(ExceptionOption.option(for: setting)?.title ?? "")”"
        }
        // A criterion's line: its value, then what decided it when the value alone did not, or for a
        // failing value, what it must be.
        func criterion(
            _ label: String,
            _ value: String,
            _ outcome: WindowManagementCriteria.Outcome,
            decidedBy setting: String = "",
            requirement: String? = nil,
            change: Change? = nil
        ) {
            let reason: String? = switch (outcome.passes, outcome.note) {
            case (true, .exception?): "allowed by \(setting)"
            case (true, .minimized?): "not checked for minimized windows"
            case (true, .hidden?): "not checked while \(appName) is hidden"
            case (false, .exception?), (false, .excluded?): "excluded by \(setting)"
            case (false, nil): requirement
            default: nil
            }
            add(["\(label): \(value)", reason].compactMap { $0 }.joined(separator: ", "), passes: outcome.passes, change: change)
        }

        if currentEntry?.isIgnored == true {
            add("Ignored: yes, by “\(ExceptionOption.ignoredTitle)”", passes: false, change: .stopIgnoring)
        } else {
            add("Ignored: no", passes: true)
        }
        let policy = switch activationPolicy {
        case .regular: "regular"
        case .accessory: "accessory"
        case .prohibited: "prohibited"
        @unknown default: "unknown"
        }
        if activationPolicy == .regular {
            add("Activation policy: regular", passes: true)
        } else if rule?.ignoreActivationPolicy == true {
            add("Activation policy: \(policy), allowed by \(quoted(\.ignoreActivationPolicy))", passes: true)
        } else {
            add("Activation policy: \(policy), must be regular", passes: false, change: .ignoreActivationPolicy)
        }

        let nonStandard = quoted(\.manageNonStandardWindows)
        for outcome in WindowManagementCriteria.evaluate(window, exceptions: rule) {
            switch outcome.criterion {
            case .role:
                if let role = window.role {
                    criterion("Role", role, outcome, decidedBy: nonStandard,
                              requirement: "must be \(kAXWindowRole)", change: .manageNonStandardWindows)
                } else {
                    add("Role: unreadable", passes: false)
                }
            case .subrole:
                criterion("Subrole", window.subrole ?? "none", outcome, decidedBy: nonStandard,
                          requirement: "must be \(kAXStandardWindowSubrole)", change: .manageNonStandardWindows)
            case .title where window.title.isEmpty:
                criterion("Title", "none", outcome, decidedBy: quoted(\.disallowEmptyTitleWindows), change: .allowEmptyTitles)
            case .title:
                criterion("Title", "“\(window.title)”", outcome, decidedBy: "“\(ExceptionOption.excludedTitlesTitle)”",
                          change: .unexcludeTitle(window.title))
            case .movable:
                criterion("Movable", window.isMovable ? "yes" : "no", outcome)
            case .zoomButton:
                switch window.zoomButton {
                case .present:
                    criterion("Zoom button", "present", outcome)
                case .none:
                    criterion("Zoom button", "none", outcome, decidedBy: quoted(\.ignoreZoomButtonRequirement),
                              requirement: "must be present", change: .ignoreZoomButtonRequirement)
                case .disabled:
                    criterion("Zoom button", "disabled", outcome, decidedBy: quoted(\.requireActiveZoomButton),
                              change: .allowDisabledZoomButton)
                }
            case .height:
                if let height = window.height {
                    criterion("Height", "\(String(format: "%g", Double(height))) points", outcome,
                              decidedBy: quoted(\.ignoreHeightRequirement),
                              requirement: "must be at least \(Int(WindowManagementCriteria.minimumHeight))",
                              change: .ignoreHeightRequirement)
                } else {
                    add("Height: unreadable", passes: false)
                }
            }
        }

        // The application's own entry starts from the one it follows now, so a pattern's settings
        // carry over and only the changes differ for it.
        var entry = currentEntry ?? ExceptionsPreferencesEntry(rule: ApplicationExceptionRule(bundleIdentifier: bundleIdentifier))
        entry.rule.bundleIdentifier = bundleIdentifier
        var changes: [Change] = []
        for change in checks.compactMap(\.change) where !changes.contains(change) {
            changes.append(change)
            change.apply(to: &entry)
        }
        let failing = checks.filter { !$0.passes }

        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.currentEntry = currentEntry
        self.checks = checks
        self.changes = changes
        self.fixedEntry = !failing.isEmpty && failing.allSatisfy { $0.change != nil } ? entry : nil
    }

    var passesEveryCheck: Bool {
        checks.allSatisfy(\.passes)
    }

    /// The entry the application follows now, with the short names the Exceptions table shows.
    var currentEntryDescription: String {
        guard let currentEntry else { return "none" }
        let shortNames = currentEntry.shortNames
        return "\(currentEntry.bundleIdentifier) (\(shortNames.isEmpty ? "none" : shortNames.joined(separator: ", ")))"
    }

    /// What precedes the changes: whether Add Exception changes the application's own entry, or
    /// adds one, starting from the settings of a pattern it follows now.
    var changesIntroduction: String {
        guard let currentEntry else {
            return "Add Exception adds an entry for \(bundleIdentifier) to Preferences → Exceptions:"
        }
        if currentEntry.bundleIdentifier == bundleIdentifier {
            return "Add Exception changes this entry in Preferences → Exceptions:"
        }
        return "Add Exception adds an entry for \(bundleIdentifier) to Preferences → Exceptions, "
            + "with the settings of \(currentEntry.bundleIdentifier) and these changes:"
    }
}
