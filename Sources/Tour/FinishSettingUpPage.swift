/// The recommended Desktop & Dock settings. The Finish setting up page, shown in a sheet from Preferences > General,
/// lists them all, each checked off while it is set; the tour's first page lists only those not set yet, each with
/// a red cross. Each setting is read from the preferences macOS keeps for it, where a missing key means the
/// setting's default. (Only separate Spaces has an API, and it gives the setting in force since login rather than
/// the one System Settings shows.)
import Foundation

extension TourPage {
    static let finishSettingUp = TourPage(title: "Finish setting up", blocks: [
        .paragraph("These settings in System Settings > Desktop & Dock are recommended."),
        .points(recommendedSettings.map { Point(lead: $0.lead, text: $0.text, mark: .check(isDone: $0.isSet)) }),
        openDesktopAndDockSettings,
        .paragraph("More suggestions, such as remapping Caps Lock, are in the README."),
        .button(title: "Open Additional Suggestions…") { AppLinks.open(AppLinks.additionalSuggestions) },
    ])

    /// The tour's part about the recommended settings not set yet, or nothing while all are. A setting set while
    /// the part shows stays in it until the page opens again.
    static func recommendedSettingsNotYetSet() -> [Block] {
        let notSet = recommendedSettings.filter { !$0.isSet() }
        guard !notSet.isEmpty else { return [] }
        return [
            .heading("Recommended changes to Desktop & Dock settings"),
            .points(notSet.map { Point(lead: $0.lead, text: $0.text, mark: .cross) }),
            openDesktopAndDockSettings,
        ]
    }

    /// Whether every recommended setting is set, for the Desktop & Dock banner in Preferences > General.
    static var isEveryRecommendedSettingSet: Bool {
        recommendedSettings.allSatisfy { $0.isSet() }
    }

    /// A recommended setting: its name in System Settings, the value recommended and why, and whether it has it.
    private struct RecommendedSetting {
        let lead: String
        let text: String
        let isSet: () -> Bool
    }

    private static let recommendedSettings = [
        RecommendedSetting(lead: "Minimize windows using:", text: "Scale Effect. Zonogy minimizes often, and Scale is quicker.",
                           isSet: { setting("mineffect", in: dock) as? String == "scale" }),
        RecommendedSetting(lead: "Minimize windows into application icon:", text: "on, so minimized windows do not fill the Dock.",
                           isSet: { setting("minimize-to-application", in: dock) as? Bool == true }),
        RecommendedSetting(lead: "Drag windows to left or right edge of screen to tile:", text: "off. It interferes with dropping windows on a New Zone Bar.",
                           isSet: { setting("EnableTilingByEdgeDrag", in: windowManager) as? Bool == false }),
        RecommendedSetting(lead: "Displays have separate Spaces:", text: "on (the macOS default).",
                           isSet: { setting("spans-displays", in: "com.apple.spaces") as? Bool != true }),
        RecommendedSetting(lead: "Stage Manager:", text: "off. Zonogy takes its place.",
                           isSet: { setting("GloballyEnabled", in: windowManager) as? Bool != true }),
    ]

    private static let openDesktopAndDockSettings = Block.button(title: "Open Desktop & Dock Settings…") {
        AppLinks.open(AppLinks.desktopAndDockSettings)
    }

    private static let dock = "com.apple.dock", windowManager = "com.apple.WindowManager"

    /// A setting as macOS keeps it in `domain`'s preferences, or nil while none is stored.
    private static func setting(_ key: String, in domain: String) -> Any? {
        CFPreferencesCopyAppValue(key as CFString, domain as CFString)
    }
}
