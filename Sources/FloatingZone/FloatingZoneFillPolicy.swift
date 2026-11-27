import CoreGraphics

/// Pure policy deciding when a floating window fills its display, which promotes it into tiling
/// zone 1 (see `AppController+FloatingZoneFill.swift`).
enum FloatingZoneFillPolicy {
    /// How far each window edge may lie from the matching edge of the display's visible area.
    /// Smaller than the menu bar (24 points or taller), so while the menu bar is shown, a window
    /// covering it, as a full-screen presentation does, never counts.
    static let edgeTolerance: CGFloat = 20

    /// True when `frame` approximately matches `visibleArea` (the display minus the menu bar and
    /// Dock): each of its edges lies within `edgeTolerance` of the area's matching edge. Both
    /// rectangles are in the same coordinates.
    static func fillsVisibleArea(_ frame: CGRect, visibleArea: CGRect) -> Bool {
        abs(frame.minX - visibleArea.minX) <= edgeTolerance
            && abs(frame.minY - visibleArea.minY) <= edgeTolerance
            && abs(frame.maxX - visibleArea.maxX) <= edgeTolerance
            && abs(frame.maxY - visibleArea.maxY) <= edgeTolerance
    }
}
