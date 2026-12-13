/// The sections and checkboxes in the Exceptions editor, in display order. Each checkbox's short
/// name also stands for it in the Exceptions table.

import Foundation

struct ExceptionOption {
    enum Section: String, CaseIterable {
        case behavior = "Window behavior"
        case exclusions = "Window exclusions"
        case compatibility = "Compatibility fixes"

        var options: [ExceptionOption] {
            ExceptionOption.all.filter { $0.section == self }
        }

        /// The count shown in the heading also decides which sections open with the editor.
        /// The list of excluded titles is one setting, however many titles it contains.
        func enabledCount(in rule: ApplicationExceptionRule) -> Int {
            let checked = options.filter { rule[keyPath: $0.setting] == true }.count
            guard self == .exclusions, let titles = rule.excludedWindowTitles else { return checked }
            let hasTitle = titles.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return checked + (hasTitle ? 1 : 0)
        }
    }

    let section: Section
    let title: String
    let shortName: String
    let tooltip: String
    let setting: WritableKeyPath<ApplicationExceptionRule, Bool?>

    /// Titles and short names of the two exceptions that aren't on/off rule settings
    static let ignoredTitle = "Ignore this application altogether"
    static let ignoredShortName = "ignored"
    static let excludedTitlesTitle = "Excluded window titles"
    static let excludedTitlesShortName = "excl"

    /// The checkbox for a rule setting.
    static func option(for setting: WritableKeyPath<ApplicationExceptionRule, Bool?>) -> ExceptionOption? {
        all.first { $0.setting == setting }
    }

    static let all: [ExceptionOption] = [
        ExceptionOption(
            section: .behavior,
            title: "Prefer app's main window",
            shortName: "preferMain",
            tooltip: "For Launcher and DockMenus, treat the window with the lowest CGWindowID as this app's main window and prefer it when choosing a window. The Launcher prefers it only while it isn't already in a zone.",
            setting: \.hasMainWindow
        ),
        ExceptionOption(
            section: .behavior,
            title: "Snap to zone on self-resize",
            shortName: "snap",
            tooltip: "Immediately snap window back when the app resizes it internally",
            setting: \.snapToZoneOnSelfResize
        ),
        ExceptionOption(
            section: .behavior,
            title: "Don't resize width",
            shortName: "keepWidth",
            tooltip: "Preserve the window's current width when Zonogy moves it into a zone; only the position and height are adjusted",
            setting: \.doNotResizeWidth
        ),
        ExceptionOption(
            section: .behavior,
            title: "Disable mouse gestures",
            shortName: "noMouseGestures",
            tooltip: "Let this app receive the gesture-modifier clicks and drags instead of Zonogy's mouse-gesture overrides",
            setting: \.disableMouseGestures
        ),
        ExceptionOption(
            section: .exclusions,
            title: "Disallow empty title windows",
            shortName: "noEmpty",
            tooltip: "Don't manage windows with empty titles from this app",
            setting: \.disallowEmptyTitleWindows
        ),
        ExceptionOption(
            section: .compatibility,
            title: "Ignore activation policy",
            shortName: "activation",
            tooltip: "Manage windows from helper/accessory apps that aren't .regular activation policy",
            setting: \.ignoreActivationPolicy
        ),
        ExceptionOption(
            section: .compatibility,
            title: "Ignore zoom button requirement",
            shortName: "zoom",
            tooltip: "Manage windows that don't have a zoom button",
            setting: \.ignoreZoomButtonRequirement
        ),
        ExceptionOption(
            section: .compatibility,
            title: "Require active zoom button",
            shortName: "activeZoom",
            tooltip: "Only manage windows whose zoom button is enabled (not grayed out)",
            setting: \.requireActiveZoomButton
        ),
        ExceptionOption(
            section: .compatibility,
            title: "Ignore height requirement",
            shortName: "height",
            tooltip: "Manage windows shorter than 250px",
            setting: \.ignoreHeightRequirement
        ),
        ExceptionOption(
            section: .compatibility,
            title: "Manage non-standard windows",
            shortName: "nonStd",
            tooltip: "Manage windows even if they report a non-standard accessibility role or subrole (e.g., AXUnknown / AXDialog, as some Adobe apps do)",
            setting: \.manageNonStandardWindows
        ),
        ExceptionOption(
            section: .compatibility,
            title: "Treat AXUnknown full-width windows as full-screen",
            shortName: "axUnknownFS",
            tooltip: "Only enable for apps where AXFullScreen is missing/unreliable (e.g., some presentation windows)",
            setting: \.treatAXUnknownFullWidthAsFullScreen
        ),
    ]
}
