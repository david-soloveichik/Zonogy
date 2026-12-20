import Foundation
import AppKit

/// Treats a window that comes to fill its display's visible area (through its zoom button, say) as
/// Control-Cmd-0 pressed with that window active: the display collapses to one tiling zone holding it.
extension AppController {
    /// Called after a move or resize of `windowId` that Zonogy did not make. Returns true when it
    /// collapsed the window's display.
    @discardableResult
    internal func collapseToOneZoneIfWindowFillsDisplay(windowId: Int) -> Bool {
        if shouldIgnoreDueToSleepWake(event: "collapseToOneZoneIfWindowFillsDisplay(\(windowId))") {
            return false
        }
        guard let managed = windowController.window(withId: windowId),
              let screenId = managed.screenDisplayId,
              managed.zoneIndex != nil || promotableFloatingZoneOccupant(on: screenId)?.windowId == windowId,
              !isScreenPausedForFullScreen(screenId),
              let descriptor = descriptor(for: screenId),
              let frame = windowController.accessibilityFrameForWindow(element: managed.backing.element, on: descriptor) else {
            return false
        }
        let visibleArea = descriptor.visibleScreenBounds
        // A tiled window Zonogy itself gave a frame filling the display (the one in a display's only
        // zone, or an oversized one ActiveFit shifted into view) does not come to fill it. (A floating
        // window's requested frame can be stale: the user moves and resizes it freely.)
        if managed.zoneIndex != nil,
           let requestedFrame = managed.requestedFrame,
           DisplayFillPolicy.fillsVisibleArea(descriptor.accessibilityToScreen(requestedFrame), visibleArea: visibleArea) {
            return false
        }
        guard DisplayFillPolicy.fillsVisibleArea(frame, visibleArea: visibleArea),
              // A window entering full screen can pass through such a frame before its pause begins.
              !FullScreenTracker.isWindowFullScreen(element: managed.backing.element) else {
            return false
        }
        // A held button may be the user's drag, still moving or resizing the window: decide at its release.
        let awaitsMouseUp = windowController.performAtLeftMouseUpIfHeld(.displayFill) { [weak self] in
            self?.collapseToOneZoneIfWindowFillsDisplay(windowId: windowId)
        }
        if awaitsMouseUp {
            return false
        }
        Logger.debug(
            "Window \(windowId) fills screen \(screenContextStore.loggingIndex(for: screenId)) " +
            "(frame \(frame)); collapsing to one zone holding it"
        )
        if managed.isInFloatingZone {
            collapseToOneZone(promoting: managed, on: screenId, reason: "window-fills-display")
            return true
        }
        return collapseToOneZone(on: screenId, focusedWindowId: windowId)
    }
}
