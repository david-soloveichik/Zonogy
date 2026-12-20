/// The tour's Welcome chapter: Zonogy's permissions and the recommended macOS settings not set yet, zones, the
/// destination, finding and moving windows, more to discover, and the Zonogy menu.
import AppKit

extension TourPage {
    static func welcomeChapter() -> [TourPage] {
        let gestureKeys = keys(ModifierCombinationPreferences.mouseGestures.modifiers.displayString)
        let minimize = shortcutKeys(.minimizeActiveWindow)

        return [
            TourPage(title: "Permissions", blocks: [
                .permissions,
                .points([
                    Point(lead: AccessibilityPermission.name, text: "is required. It lets Zonogy move and resize windows and respond to its shortcuts."),
                    Point(lead: "Screen Recording", text: "is optional. It is used only for the thumbnails of WinShot snapshots."),
                ]),
                .paragraph("Granting a permission restarts Zonogy, and this tour returns to this page."),
            ] + recommendedSettingsNotYetSet()),
            TourPage(title: "Zones", scene: "zones", blocks: [
                .paragraph("An empty zone shows a placeholder that holds the space for a window. Click a New Zone Bar at the side of the display to add a zone, and × on an empty zone to remove it."),
                .tryIt("Click a New Zone Bar, then × on the new zone. A bar disappears once no more zones can be added on its side."),
            ]),
            TourPage(title: "The destination zone", scene: "destination", blocks: [
                .paragraph("The next window opens in the destination zone, marked by a glow."),
                .paragraph("When every zone is full, new windows float above the tiles."),
                .tryIt("Minimize a window with \(minimize), then open a new window in any app, such as an email reply."),
            ]),
            TourPage(title: "Any zone as the destination", scene: "replace", blocks: [
                .paragraph("Hold \(gestureKeys) and click a zone to make it the destination, even if a window is in it. The next window replaces that window, which is minimized."),
                .tryIt("Hold \(gestureKeys) and click a window, then open a new window, such as an email reply."),
            ]),
            TourPage(title: "Finding windows", scene: "finding", blocks: [
                .points([
                    Point(lead: "Launcher (\(shortcutKeys(.showLauncher))):", text: "type to find any app or window. \(keys("Tab")) lists an app's windows."),
                    Point(lead: "CmdTab (\(shortcutKeys(.showCmdTab))):", text: "switches between windows, not apps, most recent first."),
                    Point(lead: "Dock:", text: "click an icon for the app's main or most recently used window, or hover to choose among its windows. Hold \(keys("Shift")) for the normal Dock, for example to rearrange icons."),
                ]),
                .tryIt("Hover over a running app's Dock icon."),
            ]),
            TourPage(title: "Moving and resizing", scene: "moving", blocks: [
                .paragraph("Drag a window onto another zone to move it there. A window already there swaps places."),
                .paragraph("To resize zones, hover between two zones and drag the bar that appears. Resizing a window by its own edge lasts only until you switch windows."),
                .paragraph("A window too big for its zone slides fully into view while you use it."),
                .tryIt("Drag a window onto another zone."),
            ]),
            TourPage(title: "More to discover", blocks: [
                .points([
                    Point(lead: "Floating Zone Bar (bottom edge):", text: "click it to float the next window above the tiles, or drop a window on it."),
                    Point(lead: "Drag a Dock icon, notification, file, link, or email", text: "onto an empty zone, a New Zone Bar, or the Floating Zone Bar to open it there."),
                    Point(lead: "Hold \(keys("Option"))", text: "while choosing an app in the Launcher, or dragging its Dock icon onto a zone, to open a new window of that app."),
                    Point(lead: "Hold \(gestureKeys) while dragging", text: "to float a tiled window or drop a floating window onto an occupied tiling zone."),
                    Point(lead: "Hold \(gestureKeys) before dragging", text: "to drag a window by any part, as if by its title bar."),
                ]),
                .heading("Zonogy menu"),
                .callouts([
                    Point(lead: "Should Zonogy ignore a window, or stop ignoring one?", text: "Choose this to see why and to add an exception (added to Preferences > Exceptions)."),
                    Point(lead: "This tour", text: "is under Help."),
                ], picture: "zonogy-menu"),
            ]),
        ]
    }
}
