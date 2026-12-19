import Foundation
import AppKit
import ApplicationServices

/// Zone occupants found off the screen of their zone. macOS can relocate windows when displays
/// reattach (often while sleep/wake protection ignores events), and applications can move their
/// own windows, even to coordinates no display covers. The recapture pass looks for such windows
/// after display changes and wake, and after an application moves a tiled window off its zone's
/// screen. A tiled window returns to its zone, even if it was manually resized; a floating-zone
/// occupant is minimized.
extension AppController {
    /// True when `element`'s live frame can be read and has left `screenId` (see below).
    internal func liveFrameHasLeftScreen(_ element: AXUIElement, screenId: CGDirectDisplayID) -> Bool {
        guard let position = ManagedWindow.copyCGPointValue(element: element, attribute: kAXPositionAttribute as CFString),
              let size = ManagedWindow.copyCGSizeValue(element: element, attribute: kAXSizeAttribute as CFString) else {
            return false
        }
        return frameHasLeftScreen(CGRect(origin: position, size: size), screenId: screenId)
    }

    /// True when `frame` (accessibility coordinates) has an area and none of it lies on `screenId`:
    /// the window is on another screen, or on none. A window that still overlaps its screen (one
    /// overflowing onto a neighbor, or being resized across the boundary) has not left it, and a
    /// frame without area (Accessibility can report one mid-transition) never counts.
    private func frameHasLeftScreen(_ frame: CGRect, screenId: CGDirectDisplayID) -> Bool {
        guard frame.width > 0, frame.height > 0,
              let screenBounds = screenContexts[screenId]?.descriptor.cocoaBounds else {
            return false
        }
        let cocoaFrame = CoordinateConversion.accessibilityToCocoa(
            accessibilityFrame: frame,
            primaryScreenBounds: primaryScreenBounds
        )
        let overlap = cocoaFrame.intersection(screenBounds)
        return overlap.isNull || overlap.width * overlap.height <= 0
    }

    /// Finds tiled windows whose live frame has left the screen of their zone and clears their
    /// manual-resize and ActiveFit reveal state (the sync leaves such a window at its own frame), so
    /// the caller's sync returns them to their zones. A full-screen window is skipped: macOS owns its
    /// frame. Both the tracker's record and the window's own state are consulted, since either can
    /// lag a transition. Returns the number of windows found.
    internal func releaseTiledWindowsOffTheirZoneScreen(reason: String) -> Int {
        var foundCount = 0
        for screenId in screenOrder {
            guard let context = screenContexts[screenId] else {
                continue
            }
            for zone in context.zoneController.allZones {
                guard let windowId = zone.occupantWindowId,
                      let managed = windowController.window(withId: windowId),
                      !isTrackedFullScreenWindow(managed),
                      liveFrameHasLeftScreen(managed.backing.element, screenId: screenId),
                      !FullScreenTracker.isWindowFullScreen(element: managed.backing.element) else {
                    continue
                }
                Logger.debug(
                    "\(reason.capitalized): tiled window \(windowId) is off screen \(screenContextStore.loggingIndex(for: screenId)), " +
                        "where its zone \(zone.index) is"
                )
                manualResizeDetachedWindowIds.remove(windowId)
                clearRevealModeForWindow(windowId: windowId, transitionToRest: false, reason: "\(reason)-screen-drifted")
                foundCount += 1
            }
        }
        return foundCount
    }

    /// An application (or macOS) moved a placed window off the screen of its zone (a floating
    /// occupant moved to another screen has already been re-booked there, unless a display change
    /// was pending): a recapture pass handles it once the moves settle (each further request
    /// restarts the wait). Until then its zone looks empty yet shows no placeholder.
    internal func recaptureIfPlacedWindowMovedOffItsScreen(windowId: Int, accessibilityFrame: CGRect) {
        guard let managed = windowController.window(withId: windowId),
              managed.isPlacedInZone,
              let zoneScreenId = managed.screenDisplayId,
              frameHasLeftScreen(accessibilityFrame, screenId: zoneScreenId) else {
            return
        }
        scheduleWindowRecapture(delay: 0.5, reason: "app-move")
    }

    /// Minimize floating-zone occupants whose live position no longer sits on the screen their
    /// floating slot is booked against. Zone sync preserves the stale floating slot
    /// and the tracked-but-unzoned recapture step explicitly skips floating-zone occupants, so
    /// without this pass such a window stays "managed but lost" under the placeholder of its new
    /// screen. The new screen is unlikely to reflect any specific user intent, so the window is
    /// minimized; the user can re-summon it when they need it. Returns the number minimized.
    @discardableResult
    internal func minimizeDriftedFloatingZoneOccupants(reason: String) -> Int {
        let snapshot = floatingZoneCoordinator.occupants
        guard !snapshot.isEmpty else { return 0 }

        var minimizedCount = 0
        // Screen order keeps the pass deterministic: each removal may retarget to the emptied
        // floating zone, so the order decides which one ends up targeted.
        for bookedScreenId in screenOrder {
            // Recording the live frame also catches up on moves whose notifications were ignored
            // (during sleep protection), which the target border and drop areas would miss.
            guard let windowId = snapshot[bookedScreenId],
                  let managed = windowController.window(withId: windowId),
                  !managed.isMinimizedPerAccessibility,
                  let frame = windowController.recordCachedFrame(for: managed),
                  frameHasLeftScreen(frame, screenId: bookedScreenId) else {
                continue
            }

            Logger.debug(
                "\(reason.capitalized): minimizing floating occupant window \(windowId); live frame is off screen \(screenContextStore.loggingIndex(for: bookedScreenId)), where it is booked"
            )
            let driftReason = "\(reason)-floating-screen-drifted"
            removeWindowFromAllZones(windowId: windowId, reason: driftReason)
            minimizeWindowProgrammatically(managed, reason: driftReason)
            minimizedCount += 1
        }
        return minimizedCount
    }
}
