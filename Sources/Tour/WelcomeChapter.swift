/// The tour's Welcome chapter covers setup, filling zones, changing the layout and finding windows.
import AppKit

extension TourPage {
    static func welcomeChapter(accessibilityGranted: Bool = AccessibilityPermission.isGranted) -> [TourPage] {
        let setup: [Block] = accessibilityGranted ? [
            .paragraph("Review the recommended Desktop & Dock settings. For example, Zonogy extensively uses window minimization and the option to minimize windows into their app's Dock icon avoids filling up the Dock with extra icons."),
            .button(title: "Finish setting up…") {
                TourWindowController.shared.contentViewController?.presentAsSheet(TourPageSheetViewController(page: .finishSettingUp))
            },
        ] : [
            .paragraph("Once you grant permission, Zonogy restarts and returns to this page."),
        ]

        return [
            TourPage(title: "Setup", blocks: [
                .paragraph("Zonogy needs permission to move and resize windows and respond to keyboard shortcuts."),
                .permission(.accessibility),
            ] + setup),
            TourPage(title: "Zones", scene: "zones", blocks: [
                .paragraph("Zonogy divides each display into zones, one window per zone. When you minimize or close a window, the Launcher opens in the empty zone."),
                .tryIt("Drag this tour aside, then click the yellow minimize button on a tiled window. In the Launcher, click › next to the app's name and pick the window you minimized."),
            ]),
            TourPage(title: "The destination zone", scene: "destination", blocks: [
                .paragraph("The destination zone is marked with a 'glow', indicating where the next opened window will be placed."),
                .paragraph("When every zone is occupied, the new window floats above the tiles."),
            ]),
            TourPage(title: "Changing the layout", scene: "layout", blocks: [
                .paragraph("Click a New Zone Bar at the side of the display to add a zone. (The bar isn't shown when that side is full.)"),
                .paragraph("Click × on an empty zone to remove it."),
            ]),
            TourPage(title: "Finding windows", scene: "finding", blocks: [
                .paragraph("Zonogy uses Control-Command (\(keys("⌃⌘"))) for many shortcuts and mouse gestures (configurable)."),
                .points([
                    Point(lead: "Launcher (\(shortcutKeys(.showLauncher))):", text: "type to find any app or window."),
                    Point(lead: "CmdTab (\(shortcutKeys(.showCmdTab))):", text: "switch between windows of all apps, most recent first."),
                    Point(lead: "Dock:", text: "click for the main or last-used window. Hover to choose."),
                ]),
                .paragraph("Click Zonogy's menu bar icon and choose Help > Zonogy Tour… to reopen this tour."),
                .paragraph("If Zonogy ignores a window by mistake or tiles one it shouldn't, choose Inspect Frontmost Window… from the Zonogy menu."),
            ]),
        ]
    }
}
