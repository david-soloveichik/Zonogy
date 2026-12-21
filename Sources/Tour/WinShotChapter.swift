/// The tour's WinShot chapter covers snapshots, optional permission for thumbnails, saving and switching.
import AppKit

extension TourPage {
    static func winShotChapter() -> [TourPage] {
        let shortcuts = KeyboardShortcutPreferences.shared
        let save = shortcutKeys(.saveWinShotSnapshot)
        // The chooser is worked like Command-Tab: its shortcut's modifiers are held while its key is tapped.
        let chooser = shortcuts.shortcut(for: .showWinShotChooser).map { shortcut in
            (hold: keys(String(shortcut.displayString.dropLast(shortcut.keyDisplayString.count))),
             tap: keys(shortcut.keyDisplayString))
        }
        let openChooser = chooser.map { "Hold \($0.hold) and tap \($0.tap)" }
            ?? "Use \(shortcuts.keyPhrase(for: .showWinShotChooser))"

        return [
            TourPage(title: "WinShot snapshots", scene: "winshot-switching", blocks: [
                .paragraph("A snapshot lets you restore a display's zones and the windows in them."),
                .paragraph("Closing a window removes every snapshot that includes it."),
                .toggle(
                    title: "Enable WinShot",
                    isOn: { WinShotPreferencesStore.loadEnabled() },
                    set: { AppController.shared.setWinShotEnabledFromSettings($0) }),
                .paragraph("Screen Recording is optional. WinShot uses it only for snapshot thumbnails."),
                .permission(.screenRecording),
            ]),
            TourPage(title: "Saving and restoring snapshots", scene: "winshot-display", blocks: [
                .paragraph("Press \(save) to save the arrangement on the active display, or choose Save Snapshot from the Zonogy menu. You can set up automatic saves in Preferences > Snapshots."),
                .paragraph("\(openChooser) to see the snapshots, most recent first. Tap again to step through them. Release the keys to restore the selected snapshot."),
                .points([
                    Point(lead: "Click a thumbnail", text: "to restore the snapshot. Click × to delete it."),
                    Point(lead: "Drag a thumbnail to another display", text: "to restore the snapshot there."),
                ]),
                .tryIt("With WinShot on, press \(save). Swap two tiled windows on the same display and press \(save) again. Press \(shortcutKeys(.showWinShotChooser)) to switch back."),
            ]),
        ]
    }
}
