import Foundation
import AppKit

/// Promotes a floating window that comes to fill its display's visible area (through its zoom
/// button, say) into tiling zone 1, collapsing the display to that one zone just as Control-Cmd-0
/// does for an active floating window.
extension AppController {
    /// Called after a move or resize of `windowId` that Zonogy did not make; does nothing unless the
    /// window is floating and now fills its display.
    internal func promoteFloatingWindowIfItFillsDisplay(windowId: Int) {
        if shouldIgnoreDueToSleepWake(event: "promoteFloatingWindowIfItFillsDisplay(\(windowId))") {
            return
        }
        guard let managed = windowController.window(withId: windowId),
              let screenId = managed.screenDisplayId,
              promotableFloatingZoneOccupant(on: screenId)?.windowId == windowId,
              !isScreenPausedForFullScreen(screenId),
              let descriptor = descriptor(for: screenId),
              let frame = windowController.accessibilityFrameForWindow(element: managed.backing.element, on: descriptor),
              FloatingZoneFillPolicy.fillsVisibleArea(frame, visibleArea: descriptor.visibleScreenBounds),
              // A window entering full screen can pass through such a frame before its pause begins.
              !FullScreenTracker.isWindowFullScreen(element: managed.backing.element) else {
            return
        }
        // A held button may be the user's drag, still moving or resizing the window: decide at its release.
        let awaitsMouseUp = windowController.performAtLeftMouseUpIfHeld { [weak self] in
            self?.promoteFloatingWindowIfItFillsDisplay(windowId: windowId)
        }
        if awaitsMouseUp {
            return
        }
        Logger.debug(
            "Floating window \(windowId) fills screen \(screenContextStore.loggingIndex(for: screenId)) " +
            "(frame \(frame)); collapsing to one zone with it in zone 1"
        )
        cancelZoneNavigationForTopologyChange(reason: "floating-window-fills-display")
        collapseToOneZone(promoting: managed, on: screenId, reason: "floating-window-fills-display")
    }
}
