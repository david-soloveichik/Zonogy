/// Starts, updates, and ends manual window drags and handles interruptions.
import AppKit

extension AppController {
    func windowManualMoveDidBegin(windowId: Int, frame: CGRect) {
        if shouldIgnoreDueToSleepWake(event: "windowManualMoveDidBegin(\(windowId))") {
            return
        }
        if suppressManagedMoveForUnmanagedWindowEdgeDrag(windowId: windowId, frame: frame, event: "move-begin") {
            return
        }
        if shouldSuppressManualMoveHandling(windowId: windowId, event: "move-begin") {
            return
        }
        guard let managed = windowController.window(withId: windowId) else {
            return
        }

        if isWindowInFloatingZone(windowId) {
            let floatingScreenId = managed.screenDisplayId ?? detectScreenId(for: managed)
            if areGestureModifiersHeld {
                // As when Control-Command is pressed mid-drag: the window leaves its floating zone
                // for the zone drag, and returns to it if the drag is cancelled.
                promoteFloatingDragToZone(windowId: windowId, frame: frame, originScreenId: floatingScreenId)
            } else {
                floatingDragHandler.beginDrag(windowId: windowId, originScreenId: floatingScreenId)
                Logger.debug("Floating floating zone drag began for window \(windowId)")
            }
            return
        }

        let originZoneKey = zoneKey(forManagedWindow: managed)

        activeFitSuspendForDrag(windowId: windowId)

        let originScreenId = managed.screenDisplayId ?? detectScreenId(for: managed)
        dragDropCoordinator.beginDragSession(
            windowId: windowId,
            frame: frame,
            originZoneKey: originZoneKey,
            originScreenId: originScreenId
        )
    }

    func windowManualMoveDidUpdate(windowId: Int, frame: CGRect) {
        if shouldIgnoreDueToSleepWake(event: "windowManualMoveDidUpdate(\(windowId))") {
            return
        }
        if suppressManagedMoveForUnmanagedWindowEdgeDrag(windowId: windowId, frame: frame, event: "move-update") {
            return
        }
        if shouldSuppressManualMoveHandling(windowId: windowId, event: "move-update") {
            return
        }
        if floatingDragHandler.isActive {
            floatingDragHandler.updateDrag(frame: frame)
            return
        }
        dragDropCoordinator.updateDragSession(windowId: windowId, frame: frame)
    }

    func windowManualMoveDidEnd(windowId: Int, finalFrame: CGRect) {
        if shouldIgnoreDueToSleepWake(event: "windowManualMoveDidEnd(\(windowId))") {
            return
        }
        // A manual move-end cannot belong to a gesture owned by a cursor-driven row drag;
        // defense in depth for the ownership guard in `ensureManualDragBegan` — nothing here
        // (session, sync, fallback placement, ActiveFit) may run for a spurious end.
        if dragDropCoordinator.isCursorDrivenDragActive {
            return
        }
        // However the drag ends, even with its handling suppressed: it may have changed the
        // floating window's frame, which WinShot records, and auto-save captured nothing while
        // the drag lasted.
        defer { evaluateWinShotAutoSave() }
        if suppressManagedMoveForUnmanagedWindowEdgeDrag(windowId: windowId, frame: finalFrame, event: "move-end") {
            return
        }
        if shouldSuppressManualMoveHandling(windowId: windowId, event: "move-end") {
            // The drop goes unhandled while displays stabilize, but the drag must still end:
            // nothing else clears a floating drag's handler (the suppression ends only tiled
            // drags) or resumes ActiveFit for a tiled one.
            if floatingDragHandler.draggingWindowId == windowId {
                abortFloatingDrag(windowId: windowId, reason: "manual-move-suppression")
            } else {
                activeFitResumeAfterDrag(windowId: windowId)
            }
            return
        }
        // Wherever the drag leaves the window, it may now fill its display.
        defer { collapseToOneZoneIfWindowFillsDisplay(windowId: windowId) }
        if finishFloatingDragIfActive(windowId: windowId, finalFrame: finalFrame) {
            return
        }
        // Only an activated drag displaces the window; a cancelled drag candidate (e.g. the small
        // origin shift of a left- or top-edge resize) leaves it where the user put it.
        let wasDragging = dragDropCoordinator.currentDragWindowId == windowId
        let result = dragDropCoordinator.endDragSession(windowId: windowId, finalFrame: finalFrame)

        // Re-check after zone-drag teardown: releasing the gesture modifiers on the same
        // mouse-up can resume a floating drag inside `endDragSession`.
        if finishFloatingDragIfActive(windowId: windowId, finalFrame: finalFrame) {
            return
        }

        displacedWindowCoordinator.resolve(
            result.displacedWindow,
            preferredScreenId: result.preferredScreenId,
            disposition: result.displacedDisposition
        )

        // A drag displaced the window, so any manual-resize detachment ends here: a resolved drop
        // places it afresh, and after a cancelled drag the sync returns it to its zone frame.
        if wasDragging {
            manualResizeDetachedWindowIds.remove(windowId)
        }
        syncWindowsToZones()

        if let managed = windowController.window(withId: windowId),
           managed.zoneIndex == nil,
           !result.didResolveDrop {
            if result.originatedFromFloating {
                // Floating-originated drag cancelled (e.g., dropped over empty zone with
                // the gesture modifiers held). Re-establish as a normal floating drop so
                // cross-screen swaps work correctly instead of minimizing occupants.
                if !isWindowInFloatingZone(windowId) {
                    // Mid-drag promotion cleared the floating zone; reassign to origin first.
                    let originScreenId = result.preferredScreenId ?? activeScreenId()
                    assignWindowToFloatingZone(managed, on: originScreenId, placement: .currentFrame, reason: "cancelled-floating-drag-revert")
                }
                finalizeFloatingDrop(
                    windowId: windowId,
                    finalFrame: finalFrame,
                    hoveredAddZonePill: nil,
                    hoveredFloatingScreenId: nil,
                    finalCursorPoint: nil
                )
            } else if !isWindowInFloatingZone(windowId) {
                // Window vanished mid-drag; snap it back into regular placement flow.
                windowPlacementManager.placeNewWindow(managed, preferredScreenId: result.preferredScreenId)
            }
        }

        activeFitResumeAfterDrag(windowId: windowId)
    }

    private func finishFloatingDragIfActive(windowId: Int, finalFrame: CGRect) -> Bool {
        guard floatingDragHandler.isActive else {
            return false
        }
        // The mouse-up settles gesture-modifier changes since the last move, as a move would:
        // the drag can turn into a zone drag (or back into a tiled one), which the drag
        // coordinator then ends.
        floatingDragHandler.updateDrag(frame: finalFrame)
        guard floatingDragHandler.isActive else {
            return false
        }
        floatingDragHandler.endDrag(finalFrame: finalFrame)
        activeFitResumeAfterDrag(windowId: windowId)
        refreshResizeHandles()
        return true
    }

    // MARK: - Cancellation and gesture ownership

    /// Terminally tears down every piece of an in-flight manual gesture for `windowId`: the
    /// tiled drag session, the floating drag handler, the WindowController move tracking
    /// (blocked through mouse-up so the held button cannot restart the drag), the drag's
    /// ActiveFit suppression, and any pending tiled-to-floating conversion. Every step is a
    /// no-op for a window without the corresponding state.
    internal func terminateManualGestureState(for windowId: Int) {
        var hadGesture = false
        if dragDropCoordinator.currentManualDragWindowId == windowId {
            // Ensure overlays go away when the dragged window disappears. Cursor-driven
            // chooser-row sessions are deliberately not manual gestures: they survive their
            // window's minimize/eviction and are cancelled by the chooser lifecycle instead.
            dragDropCoordinator.tearDownDragSession()
            hadGesture = true
        }
        if floatingDragHandler.draggingWindowId == windowId {
            // A floating-zone drag uses a separate handler and overlay manager from the tiled
            // coordinator, so it needs its own teardown — without it, a window that disappears
            // mid floating-drag leaves the blue zone overlays stuck on screen.
            floatingDragHandler.abortDrag()
            hadGesture = true
        }
        if windowController.cancelManualDragTracking(windowId: windowId) {
            hadGesture = true
        }
        if hadGesture {
            // Clear-only: the window is leaving its assignment, so the normal resume's
            // re-evaluation would act on stale state. Gated to actual gestures so unrelated
            // suppressions (e.g. WinShot's timed one) are never touched.
            activeFitClearDragSuppression(windowId: windowId)
        }
        // Deliberately unconditional, unlike the gesture-gated steps above: a stale conversion
        // context must die even when its drag state is already gone.
        tiledToFloatingDragContexts.removeValue(forKey: windowId)
    }

    func isCursorDrivenDragActive() -> Bool {
        dragDropCoordinator.isCursorDrivenDragActive
    }

    /// Claims the in-progress mouse gesture for a cursor-driven chooser-row drag: cancels any
    /// manual drag that pre-threshold app-driven moves may have activated, then blocks
    /// manual-drag candidates until the gesture's mouse-up. Cancellation — not disappearance:
    /// the phantom drag's window is still managed, so this mirrors the abnormal-abort flow —
    /// a tiled-to-floating conversion it made is reverted (restoring the origin and the
    /// displaced occupant), and ActiveFit resumes with the restored assignment. (When the
    /// revert instead recovered through normal placement because the origin was taken, the
    /// suppression is already cleared and the placement pipeline owns re-evaluation.)
    func claimMouseGestureForCursorDrivenDrag() {
        if let phantomWindowId = windowController.currentDraggingWindowId {
            if dragDropCoordinator.currentManualDragWindowId == phantomWindowId {
                dragDropCoordinator.tearDownDragSession()
            }
            if floatingDragHandler.draggingWindowId == phantomWindowId {
                floatingDragHandler.abortDrag()
            }
            cancelTiledFloatingConversionIfNeeded(windowId: phantomWindowId, reason: "cursor-drag-claim")
            windowController.cancelManualDragTracking(windowId: phantomWindowId)
            activeFitResumeAfterDrag(windowId: phantomWindowId)
        }
        windowController.suppressManualDragUntilMouseUp()
    }

    func windowManualMoveDidAbort(windowId: Int) {
        if shouldIgnoreDueToSleepWake(event: "windowManualMoveDidAbort(\(windowId))") {
            return
        }
        // WinShot auto-save captured nothing while the drag lasted (see `isWindowDragHeld`).
        defer { evaluateWinShotAutoSave() }
        if floatingDragHandler.isActive {
            abortFloatingDrag(windowId: windowId, reason: "floating-drag-abort")
            return
        }
        if dragDropCoordinator.currentDragWindowId == windowId {
            // Tear down overlays when the OS/host app ends the drag without a mouse-up.
            dragDropCoordinator.tearDownDragSession()
            syncWindowsToZones()
        }
        activeFitResumeAfterDrag(windowId: windowId)
    }

    /// Ends a floating drag without its drop: removes its overlays, reverts a Control-Command
    /// conversion of a tiled drag (returning the window to its zone), and resumes ActiveFit.
    private func abortFloatingDrag(windowId: Int, reason: String) {
        floatingDragHandler.abortDrag()
        cancelTiledFloatingConversionIfNeeded(windowId: windowId, reason: reason)
        activeFitResumeAfterDrag(windowId: windowId)
    }
}
