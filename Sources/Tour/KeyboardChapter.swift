/// The Keyboard chapter covers layout shortcuts, navigating between zones and using shortcuts in a selected zone.
import AppKit

extension TourPage {
    static func keyboardChapter() -> [TourPage] {
        let shortcuts = KeyboardShortcutPreferences.shared
        let addZone = shortcutKeys(.addZone)
        let minimize = shortcutKeys(.minimizeActiveWindow)
        let oneZone = shortcutKeys(.collapseToOneZone)
        let gestureKeys = keys(ModifierCombinationPreferences.mouseGestures.modifiers.displayString)
        let clear = shortcutKeys(.clearOrResetZones)
        let hold = keys(ModifierCombinationPreferences.zoneNavigation.modifiers.displayString)
        // An action inside the gesture borrows the key of its shortcut.
        func key(_ action: KeyboardShortcutPreferences.ShortcutAction) -> String {
            shortcuts.shortcut(for: action).map { keys($0.keyDisplayString) } ?? "the \(action.displayName) key"
        }
        let move = key(.moveFocusedWindowToTargetZone)
        let remove = key(.removeZone)
        let removeLabel = remove == keys("-") ? "minus (\(remove))" : remove

        return [
            TourPage(title: "Adding and removing zones", scene: "keyboard-zones", blocks: [
                .paragraph("You can use Zonogy without keyboard shortcuts, but they can make you more efficient."),
                .paragraph("Press \(addZone) to add a zone. The Launcher opens in the new zone."),
                .paragraph("Press \(minimize) to minimize the focused window or \(keys("⌘W")) to close it. The Launcher opens in the empty zone. Press the same shortcut again to remove the zone."),
            ]),
            TourPage(title: "One zone", scene: "keyboard-one-zone", blocks: [
                .paragraph("Press \(oneZone) to keep only the focused window's zone, or hold \(gestureKeys) and double-click a window. That window fills the display, and Zonogy minimizes the others."),
            ]),
            TourPage(title: "Clearing the display", scene: "keyboard-clear", blocks: [
                .paragraph("Press \(clear) to minimize all windows on the display. The zones stay in place. Press the shortcut again to go back to one zone."),
            ]),
            TourPage(title: "Stepping between zones", scene: "keyboard-stepping", blocks: [
                .paragraph("Hold \(hold) and use the arrow keys to move the circle from zone to zone."),
                .paragraph("Jump keys take you straight to a zone or display. See Preferences > Shortcuts."),
                .paragraph("Release \(hold) to focus the window in the selected zone. If the zone is empty, it becomes the destination."),
                .tryIt("Hold \(hold), press a few arrow keys, then release \(hold)."),
            ]),
            TourPage(title: "Shortcuts for the selected zone", scene: "keyboard-acting", blocks: [
                .paragraph("Keep holding \(hold) to use these shortcuts in the selected zone. Press \(keys("esc")) to cancel."),
                .points([
                    Point(lead: move, text: "moves the focused window into this zone."),
                    Point(lead: key(.showLauncher), text: "makes this zone the destination and opens the Launcher."),
                    Point(lead: key(.addZone), text: "adds a zone, \(removeLabel) removes this zone, and \(key(.minimizeActiveWindow)) minimizes its window."),
                ]),
                .tryIt("Click a tiled window. Hold \(hold), use the arrows to select another zone, then press \(move)."),
            ]),
        ]
    }
}
