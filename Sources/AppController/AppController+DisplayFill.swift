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
              managed.zoneIndex != nil || promotableFloatingZoneOccupant(on: screenId)?.windowId == windowId else {
            return false
        }
        // A tiled window Zonogy itself gave a frame filling the display (the one in a display's only
        // zone, or an oversized one ActiveFit shifted into view) does not come to fill it. (A floating
        // window's requested frame can be stale: the user moves and resizes it freely.)
        if managed.zoneIndex != nil,
           let requestedFrame = managed.requestedFrame,
           fillsVisibleArea(requestedFrame, of: screenId) {
            return false
        }
        guard let frame = displayFillingFrame(of: managed, on: screenId) else {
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

    /// The same for a window that came back to display `screenId` and is not placed yet: it may have
    /// come to fill the display while it was gone. A collapse also activates the window, as placing
    /// it in the floating zone would.
    internal func collapseToOneZoneIfReturningWindowFillsDisplay(
        _ managed: ManagedWindow,
        on screenId: CGDirectDisplayID
    ) -> Bool {
        // During a window drag, the collapse could minimize the window being dragged.
        guard !isManagedWindowDragInProgress,
              displayFillingFrame(of: managed, on: screenId) != nil else {
            return false
        }
        collapseToOneZone(promoting: managed, on: screenId, reason: "returning-window-fills-display")
        raiseWindow(managed)
        return true
    }

    /// The live frame of `managed`, in accessibility coordinates, if it fills the visible area of
    /// display `screenId` and full screen is not involved.
    private func displayFillingFrame(of managed: ManagedWindow, on screenId: CGDirectDisplayID) -> CGRect? {
        guard !isScreenPausedForFullScreen(screenId),
              let frame = windowController.actualFrameInAccessibilityCoordinates(for: managed),
              fillsVisibleArea(frame, of: screenId),
              // A window entering full screen can pass through such a frame before its pause begins.
              !FullScreenTracker.isWindowFullScreen(element: managed.backing.element) else {
            return nil
        }
        return frame
    }

    /// Whether `frame`, in accessibility coordinates, fills the visible area of display `screenId`.
    private func fillsVisibleArea(_ frame: CGRect, of screenId: CGDirectDisplayID) -> Bool {
        guard let descriptor = descriptor(for: screenId) else {
            return false
        }
        return DisplayFillPolicy.fillsVisibleArea(
            descriptor.accessibilityToScreen(frame),
            visibleArea: descriptor.visibleScreenBounds
        )
    }
}
