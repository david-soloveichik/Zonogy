/// The tour's Mouse chapter: moving windows and resizing zones by dragging, making any zone the destination with
/// the modifier keys, and dragging with the modifier keys: by any part of a window, and between tiling and floating.
import AppKit

extension TourPage {
    static func mouseChapter() -> [TourPage] {
        let gestureKeys = keys(ModifierCombinationPreferences.mouseGestures.modifiers.displayString)

        return [
            TourPage(title: "Moving and resizing", scene: "moving", blocks: [
                .paragraph("Drag a window onto another zone to move it there. A window already there swaps places."),
                .paragraph("To resize zones, hover between two zones and drag the bar that appears. Resizing a window by its own edge lasts only until you switch windows."),
                .paragraph("A window too big for its zone slides fully into view while you use it."),
                .tryIt("Drag a window onto another zone."),
            ]),
            TourPage(title: "Any zone as the destination", scene: "replace", blocks: [
                .paragraph("Hold \(gestureKeys) and click a zone to make it the destination, even if a window is in it. The next window replaces that window, which is minimized."),
                .tryIt("Hold \(gestureKeys) and click a window, then open a new window, such as an email reply."),
            ]),
            TourPage(title: "Dragging with the modifier keys", scene: "modifier-drag", blocks: [
                .paragraph("Hold \(gestureKeys) and drag any part of a window to move it, as if by its title bar."),
                .paragraph("While dragging, release \(gestureKeys) and hold it again to switch between tiling and floating."),
                .tryIt("Hold \(gestureKeys) and drag a window by its middle, then release \(gestureKeys) and hold it again."),
            ]),
        ]
    }
}
