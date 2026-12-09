/// The tour's Finish setting up page: the recommended Desktop & Dock settings, each checked off while it is set.
/// The Welcome chapter shows it, and so does a sheet in Preferences > General. Each setting is read from the
/// preferences macOS keeps for it, where a missing key means the setting's default. (Only separate Spaces has an
/// API, and it gives the setting in force since login rather than the one System Settings shows.)
import Foundation

extension TourPage {
    static let finishSettingUp = TourPage(title: "Finish setting up", blocks: [
        .paragraph("These settings in System Settings > Desktop & Dock are recommended."),
        .points([
            Point(lead: "Minimize windows using:", text: "Scale Effect. Zonogy minimizes often, and Scale is quicker.",
                  isDone: { setting("mineffect", in: dock) as? String == "scale" }),
            Point(lead: "Minimize windows into application icon:", text: "on, so minimized windows do not fill the Dock.",
                  isDone: { setting("minimize-to-application", in: dock) as? Bool == true }),
            Point(lead: "Drag windows to left or right edge of screen to tile:", text: "off. It interferes with dropping windows on a New Zone Bar.",
                  isDone: { setting("EnableTilingByEdgeDrag", in: windowManager) as? Bool == false }),
            Point(lead: "Displays have separate Spaces:", text: "on (the macOS default).",
                  isDone: { setting("spans-displays", in: "com.apple.spaces") as? Bool != true }),
            Point(lead: "Stage Manager:", text: "off. Zonogy takes its place.",
                  isDone: { setting("GloballyEnabled", in: windowManager) as? Bool != true }),
        ]),
        .button(title: "Open Desktop & Dock Settings…") { AppLinks.open(AppLinks.desktopAndDockSettings) },
        .paragraph("More suggestions, such as remapping Caps Lock, are in the README."),
        .button(title: "Open Additional Suggestions…") { AppLinks.open(AppLinks.additionalSuggestions) },
    ])

    private static let dock = "com.apple.dock", windowManager = "com.apple.WindowManager"

    /// A setting as macOS keeps it in `domain`'s preferences, or nil while none is stored.
    private static func setting(_ key: String, in domain: String) -> Any? {
        CFPreferencesCopyAppValue(key as CFString, domain as CFString)
    }
}
