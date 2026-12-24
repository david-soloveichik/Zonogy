/// The Mouse chapter covers moving windows, resizing zones, dragging from the Dock and choosing a destination.
import AppKit

extension TourPage {
    static func mouseChapter() -> [TourPage] {
        let gestureKeys = keys(ModifierCombinationPreferences.mouseGestures.modifiers.displayString)

        return [
            TourPage(title: "Moving and resizing", scene: "moving", blocks: [
                .paragraph("Drag a tiled window to another zone. If that zone is occupied, the windows swap places."),
                .paragraph("Drag a floating zone window onto a New Zone Bar to place it in a new tiling zone."),
                .paragraph("To resize two zones, hover between them and drag the bar that appears. If you resize a window by its edge, it snaps back when you switch windows."),
            ]),
            TourPage(title: "Dragging from the Dock", scene: "dock-drag", blocks: [
                .paragraph("Drag an app's Dock icon onto a zone to open its main or last-used window there."),
                .paragraph("To choose a specific window, hover over the Dock icon and drag the window's name from the menu."),
                .paragraph("Hold \(keys("Shift")) for the usual Dock actions (e.g., to rearrange Dock icons)."),
            ]),
            TourPage(title: "More ways to drag from the Dock", scene: "dock-drag-more", blocks: [
                .paragraph("Drop a Dock icon or window on a New Zone Bar to open it in a new zone."),
                .paragraph("Or on a floating zone window to replace it at the same size and position."),
                .paragraph("Hold \(keys("Option")) while dragging to open a new window of the app instead."),
            ]),
            TourPage(title: "Choosing a destination zone", scene: "replace", blocks: [
                .paragraph("Zonogy uses Control-Command (\(keys("⌃⌘"))) for many shortcuts and mouse gestures (configurable)."),
                .paragraph("Hold \(gestureKeys) and click any zone to make it the destination. If the zone already has a window, Zonogy minimizes it when the next one opens there."),
                .paragraph("Drop a file on an empty zone or a New Zone Bar to open it there."),
                .paragraph("Click the Floating Zone Bar at the bottom of the display to make the next window float above the tiles. You can also drop windows and other items on the bar."),
            ]),
            TourPage(title: "Dragging with modifier keys", scene: "modifier-drag", blocks: [
                .paragraph("Hold \(gestureKeys) and drag anywhere inside a window to move it."),
                .paragraph("While still dragging, release and tap \(gestureKeys) again to switch between tiling and floating."),
                .tryIt("Hold \(gestureKeys) and drag a window by its center. Keep dragging as you release \(gestureKeys) and then tap \(gestureKeys)."),
            ]),
        ]
    }
}
