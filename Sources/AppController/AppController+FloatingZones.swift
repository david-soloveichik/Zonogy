import Foundation
import AppKit

/// AppController extension for floating zone assignment and management.
extension AppController {
    func floatingZoneOccupant(on screenId: CGDirectDisplayID) -> ManagedWindow? {
        floatingZoneCoordinator.occupant(on: screenId)
    }

    /// The floating-zone occupant of `screenId` that the promotion rules may move into a tiling
    /// zone: any occupant but a full-screen one, whose frame macOS controls (and which overlaps
    /// every zone).
    func promotableFloatingZoneOccupant(on screenId: CGDirectDisplayID) -> ManagedWindow? {
        guard let occupant = floatingZoneOccupant(on: screenId), !isTrackedFullScreenWindow(occupant) else {
            return nil
        }
        return occupant
    }

    func isWindowInFloatingZone(_ windowId: Int) -> Bool {
        floatingZoneCoordinator.isWindowInFloatingZone(windowId)
    }

    /// Each floating window, by display, as a drop area, in accessibility coordinates: the part of
    /// the window within its own display's visible area, like the zones (never under the menu bar
    /// or Dock, never on another display, so areas never overlap). Read from Zonogy's records (the
    /// frame last observed, kept current by the window's move and resize notifications), so a drag
    /// can ask on every move. Displays paused for full screen take no drops.
    func floatingWindowDropAreas() -> [CGDirectDisplayID: CGRect] {
        var areas: [CGDirectDisplayID: CGRect] = [:]
        for (screenId, context) in screenContexts where !isScreenPausedForFullScreen(screenId) {
            let visibleBounds = context.descriptor.screenToAccessibility(context.descriptor.visibleScreenBounds)
            guard let occupant = floatingZoneOccupant(on: screenId),
                  let frame = occupant.cachedFrame?.intersection(visibleBounds),
                  !frame.isEmpty else {
                continue
            }
            areas[screenId] = frame
        }
        return areas
    }

    /// An eviction can strike a window mid floating drag — a new arrival filling the targeted
    /// floating zone, occlusion or focus minimization, recapture, or Clear Zones. Terminate
    /// the window's whole gesture so a later mouse-up or abort cannot restore stale state over
    /// the newer placement; per the conversion policy, nothing is restored on the evicted
    /// window's behalf. A no-op for the ordinary case of an evicted window not being dragged.
    func floatingOccupantEvicted(windowId: Int) {
        terminateManualGestureState(for: windowId)
    }

    func cancelPendingMinimization(windowId: Int) {
        deferredMinimizationCoordinator.cancel(windowId: windowId)
    }

    func queueDeferredMinimization(windowId: Int, reason: String) {
        deferredMinimizationCoordinator.queue(windowId: windowId, reason: reason)
    }

    /// Whether a mouse gesture is in progress: the left button is held, or a drag its release ended
    /// is still to be resolved (a window drag's release, or an external drag's drop, is handled a
    /// moment after it happens).
    var isMouseGestureInProgress: Bool {
        MouseButtons.isLeftMouseButtonDown()
            || isManagedWindowDragInProgress
            || externalZoneDropInterceptor.isExternalDragInFlight
    }

    func prepareForDeferredMinimization(windowId: Int, reason: String) -> DeferredMinimizationVerdict {
        floatingZoneCoordinator.prepareForDeferredMinimization(windowId: windowId, reason: reason)
    }

    func assignWindowToFloatingZone(
        _ managed: ManagedWindow,
        on screenId: CGDirectDisplayID,
        placement: FloatingPlacement = .standard,
        activate: Bool = true,
        reason: String,
        displacement: DisplacementStrategy = .synchronous
    ) {
        // Invariant: when a floating-zone window is active, no tiled window on its display should
        // remain in ActiveFit reveal mode. Exit reveal mode there before assigning to the floating zone.
        exitRevealMode(on: screenId, reason: "floating-zone-assignment")

        floatingZoneCoordinator.assign(
            managed,
            to: screenId,
            placement: placement,
            activate: activate,
            reason: reason,
            displacement: displacement
        )
    }

    /// Checks all screens for floating zone occupants that can be promoted into empty tiling zones.
    /// This is called automatically at the end of syncWindowsToZones when a tiling zone
    /// became newly empty since the previous sync pass.
    ///
    /// - Parameter newlyEmptiedZones: Zone keys that transitioned from occupied to empty since the prior sync.
    /// - Parameter excluding: Optional window ID to exclude from promotion (used when a window
    ///   was just placed INTO the floating zone to prevent immediately moving it back out).
    /// - Parameter reason: Logging reason for the promotion.
    func promoteFloatingZoneOccupantsIfNeeded(
        newlyEmptiedZones: Set<ZoneKey>,
        excluding windowId: Int? = nil,
        reason: String
    ) {
        for screenId in screenOrder {
            guard let occupant = promotableFloatingZoneOccupant(on: screenId) else {
                continue
            }

            // Don't promote the excluded window (e.g., window just placed into floating zone)
            if let excludeId = windowId, occupant.windowId == excludeId {
                continue
            }

            guard let context = screenContexts[screenId] else {
                continue
            }

            // Only promote if the floating window overlaps the emptied zone's frame.
            guard let occupantFrame = windowController.actualFrameInAccessibilityCoordinates(for: occupant) else {
                continue
            }

            let descriptor = context.descriptor
            let candidateKeys: [ZoneKey] = newlyEmptiedZones
                .filter { $0.screenId == screenId }
                .filter { key in
                    guard let zone = context.zoneController.zone(at: key.index) else { return false }
                    let zoneFrame = descriptor.screenToAccessibility(zone.frame)
                    return FloatingZoneOverlapPolicy.overlapsZoneFrame(
                        floatingFrame: occupantFrame,
                        zoneFrame: zoneFrame
                    )
                }
                .sorted(by: { $0.index < $1.index })

            guard !candidateKeys.isEmpty else {
                continue
            }

            let preferredKey: ZoneKey? = {
                guard let targeted = targetedZoneKey,
                      targeted.screenId == screenId,
                      candidateKeys.contains(targeted),
                      let zone = context.zoneController.zone(at: targeted.index),
                      isZoneEffectivelyEmpty(zone) else {
                    return nil
                }
                return targeted
            }()

            let fallbackKey: ZoneKey? = {
                for key in candidateKeys {
                    guard let zone = context.zoneController.zone(at: key.index),
                          isZoneEffectivelyEmpty(zone) else {
                        continue
                    }
                    return key
                }
                return nil
            }()

            guard let zoneKey = preferredKey ?? fallbackKey else {
                continue
            }

            Logger.debug("Promoting floating zone occupant \(occupant.windowId) to zone \(zoneKey.index) on screen \(screenContextStore.loggingIndex(for: screenId)) (reason: \(reason))")
            // Explicit floating→tile promotion: the source emptying itself must not retarget —
            // the move rule decides (placeWindow applies it via origin/destination involvement).
            windowPlacementManager.placeWindow(
                occupant,
                into: .tiled(zoneKey),
                reason: reason,
                forceRetargetAfterFill: false
            )
        }
    }

    /// Promotes `screenId`'s floating-zone occupant into its empty tiling zone `zoneIndex` when the
    /// occupant's frame overlaps the zone's (a new zone, or an activated placeholder). Returns
    /// whether it did; the caller syncs.
    @discardableResult
    func promoteFloatingOccupantIfOverlapping(zoneIndex: Int, on screenId: CGDirectDisplayID, reason: String) -> Bool {
        guard let occupant = promotableFloatingZoneOccupant(on: screenId),
              let context = screenContexts[screenId],
              let zone = context.zoneController.zone(at: zoneIndex),
              isZoneEffectivelyEmpty(zone),
              let occupantFrame = windowController.actualFrameInAccessibilityCoordinates(for: occupant),
              FloatingZoneOverlapPolicy.overlapsZoneFrame(
                floatingFrame: occupantFrame,
                zoneFrame: context.descriptor.screenToAccessibility(zone.frame)
              ) else {
            return false
        }
        Logger.debug("Promoting floating zone occupant \(occupant.windowId) into zone \(zoneIndex) on screen \(screenContextStore.loggingIndex(for: screenId)) (reason: \(reason))")
        // Explicit floating→tile promotion: don't retarget on removal of the floating source.
        windowPlacementManager.placeWindow(
            occupant,
            into: .tiled(ZoneKey(screenId: screenId, index: zoneIndex)),
            reason: reason,
            forceRetargetAfterFill: false
        )
        return true
    }

    func clearFloatingZone(for windowId: Int, reason: String) {
        floatingZoneCoordinator.clear(windowId: windowId, reason: reason)
        clearFloatingZoneProtection(windowId: windowId)
    }

    func handleFloatingZoneFocusChange(pid: pid_t, focusedWindowId: Int?) {
        floatingZoneCoordinator.handleFocusChange(pid: pid, focusedWindowId: focusedWindowId)
    }

    func handleFloatingZoneActivationChange(focusedPid: pid_t?, reason: String) {
        floatingZoneCoordinator.handleActivationChange(focusedPid: focusedPid, reason: reason)
    }

    func hasAvailableTiledZone() -> Bool {
        floatingZoneCoordinator.hasAvailableTiledZone()
    }

    func screenIdForAccessibilityFrame(_ frame: CGRect) -> CGDirectDisplayID? {
        let cocoaFrame = CoordinateConversion.accessibilityToCocoa(
            accessibilityFrame: frame,
            primaryScreenBounds: primaryScreenBounds
        )
        return screenIdForCocoaFrame(cocoaFrame)
    }

    func finalizeFloatingDrop(
        windowId: Int,
        finalFrame: CGRect,
        hoveredAddZonePill: AddZonePillKey?,
        hoveredFloatingScreenId: CGDirectDisplayID?,
        finalCursorPoint: CGPoint?
    ) {
        floatingZoneCoordinator.finalizeFloatingDrop(
            windowId: windowId,
            finalFrame,
            hoveredAddZonePill: hoveredAddZonePill,
            hoveredFloatingScreenId: hoveredFloatingScreenId,
            finalCursorPoint: finalCursorPoint,
            dropOrigin: tiledToFloatingDragContexts[windowId]
                .map { .convertedTiledDrag(originZoneKey: $0.originZoneKey) } ?? .floatingWindow
        )
        tiledToFloatingDragContexts.removeValue(forKey: windowId)
    }

    /// Requests occlusion-based minimization of the floating-zone occupant on `screenId`
    /// after a window was placed into a tiling zone on that screen.
    /// This does not guarantee the floating zone is emptied.
    func queueOcclusionBasedFloatingZoneMinimizationIfNeeded(on screenId: CGDirectDisplayID, excluding windowId: Int? = nil, reason: String) {
        guard let occupant = floatingZoneOccupant(on: screenId) else {
            return
        }
        if let windowId, occupant.windowId == windowId {
            return
        }
        if shouldProtectFloatingZoneOccupant(windowId: occupant.windowId) {
            let screenIndex = screenContextStore.loggingIndex(for: screenId)
            Logger.debug("Skipping floating zone minimization for protected floating-zone window \(occupant.windowId) on screen \(screenIndex) (reason: \(reason))")
            extendFloatingZoneProtection(windowId: occupant.windowId)
            return
        }
        queueDeferredMinimization(windowId: occupant.windowId, reason: "occlusion-check-\(reason)")
    }

    func activateFloatingZoneWindow(_ managed: ManagedWindow, reason: String) {
        activateFloatingZoneWindow(managed, reason: reason, afterActivation: nil)
    }

    /// For `afterActivation`, see `scheduleWindowRaise`.
    func activateFloatingZoneWindow(_ managed: ManagedWindow, reason: String, afterActivation: (() -> Void)?) {
        let logPrefix = "Floating zone activation"
        let pid = managed.backing.pid
        let element = managed.backing.element
        let windowId = managed.windowId

        // Workaround: without this, the window may appear behind tiled windows.
        // See SPECIFICATION-IMPLEMENTATION.md "Floating zone activation workaround".
        NSApp.activate()
        scheduleWindowRaise(
            pid: pid,
            element: element,
            cgWindowId: managed.backing.cgWindowId,
            logPrefix: logPrefix,
            reason: reason,
            afterActivation: afterActivation,
            afterRaise: { [weak self] in
                // Extend protection after the async activation to cover any subsequent focus events.
                self?.extendFloatingZoneProtection(windowId: windowId)
            }
        )
    }

}
