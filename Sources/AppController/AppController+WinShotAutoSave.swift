/// Follows each display's arrangement for WinShot: notes when a saved arrangement leaves the screen,
/// feeds the arrangement states to the settle-timer scheduler whenever they may have changed, and,
/// once an arrangement settles, captures it ("after every change" auto-save) or marks its saved
/// snapshot as the one on screen.
import AppKit

extension AppController {
    /// Re-evaluate auto-save. Changes to which windows occupy the zones arrive through
    /// `scheduleWinShotAutoSaveEvaluation()`. Geometry and the displays tracked are re-checked at
    /// the end of every full zone sync, after window moves and resizes, and when a display becomes
    /// trackable again without a sync; settings changes re-check too. Computes each tracked display's
    /// arrangement state, ends the on-screen life of a snapshot whose arrangement the display no
    /// longer shows, and lets the scheduler (re)arm or cancel per-display settle timers; what
    /// settling does comes later, only if the arrangement survives the configured delay.
    /// Cheap, and without effect when nothing changed.
    internal func evaluateWinShotAutoSave() {
        guard isWinShotEnabled else {
            winShotAutoSaveScheduler.reset()
            return
        }
        // Wait out a window drag, keeping what is tracked: the re-check when the drag ends (see
        // `windowManualMoveDidEnd` and `windowManualMoveDidAbort`) arms whatever changed meanwhile.
        guard !isWindowDragHeld else {
            return
        }

        var currentStates: [CGDirectDisplayID: WinShotArrangementState] = [:]
        for screenId in screenOrder {
            // Skip screens in, or still leaving, a full-screen Space — their tiling layout isn't
            // user-facing, and dropping them here cancels and forgets any pending settle timer.
            guard !isScreenInOrLeavingFullScreen(screenId) else {
                continue
            }
            guard let state = currentWinShotArrangementState(on: screenId) else {
                continue
            }
            // A snapshot of another arrangement that was live here has just left the screen: its
            // windows are captured now, as they last looked in it.
            winShotManager.leaveLiveSnapshot(
                on: screenId,
                unlessMatching: state.occupancy,
                windowController: windowController
            )
            // Only track arrangements that have something to capture; an all-empty screen produces no
            // snapshot (and dropping it here cleanly cancels a pending timer when a zone empties out).
            guard signatureHasOccupant(state.occupancy) else {
                continue
            }
            currentStates[screenId] = state
        }

        winShotAutoSaveScheduler.reconcile(
            currentStates: currentStates,
            delay: SecondsPreference.settleDelay.loadDuration(),
            onSettle: { [weak self] screenId, armedState in
                self?.winShotArrangementDidSettle(on: screenId, armedOccupancy: armedState.occupancy)
            }
        )
    }

    /// Re-evaluates auto-save on the next main-queue turn, once however often it is requested
    /// before then, so the check sees the arrangement a change ends with rather than its steps.
    /// The zone controllers and the floating-zone coordinator request it whenever the windows
    /// occupying their zones change, whatever made the change.
    internal func scheduleWinShotAutoSaveEvaluation() {
        guard !isWinShotAutoSaveEvaluationScheduled else {
            return
        }
        isWinShotAutoSaveEvaluationScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isWinShotAutoSaveEvaluationScheduled = false
            self.evaluateWinShotAutoSave()
        }
    }

    /// Whether a window is being dragged. A drag can hold a passing arrangement: a Control-Command
    /// drag takes the window out of its zone until the drop. (The window controller's own record of
    /// the drag covers the moment a tiled drag turns into a floating one, when neither of the other
    /// two holds it.) The held button keeps drag state that an interrupted drag left behind from
    /// stopping auto-save.
    private var isWindowDragHeld: Bool {
        (dragDropCoordinator.currentManualDragWindowId != nil || floatingDragHandler.isActive
            || windowController.currentDraggingWindowId != nil)
            && MouseButtons.isLeftMouseButtonDown()
    }

    private func currentWinShotArrangementState(on screenId: CGDirectDisplayID) -> WinShotArrangementState? {
        guard let context = screenContexts[screenId],
              let occupancy = currentSnapshotOccupancySignature(on: screenId) else {
            return nil
        }
        let tiledWindowIds = Set(occupancy.tiledWindowIdsByZoneIndex.values)
        return WinShotArrangementState(
            occupancy: occupancy,
            zoneFrames: context.zoneController.allZones.map(\.frame),
            floatingWindowFrame: floatingZoneCoordinator.occupant(on: screenId)?.cachedFrame,
            stickyResizeSizes: rememberedManualResizeSizesByWindowId.filter { tiledWindowIds.contains($0.key) }
        )
    }

    /// Opening the chooser with change tracking on behaves as if Control-Command-/ were pressed right
    /// before it: capture the current arrangement now so it's present in the chooser from the start.
    /// Change tracking keeps running normally; settled captures just don't refresh an open chooser.
    internal func captureWinShotSnapshotForChooserOpenIfNeeded(on screenId: CGDirectDisplayID) {
        // Same rule as the settle captures: transition-time state is not a valid arrangement.
        guard isWinShotChangeTrackingEnabled, !isScreenInOrLeavingFullScreen(screenId) else {
            return
        }
        createWinShotSnapshot(on: screenId, reason: "winshot-chooser-open")
    }

    /// Fired by the scheduler once a screen's arrangement has been stable for the settle delay.
    private func winShotArrangementDidSettle(
        on screenId: CGDirectDisplayID,
        armedOccupancy: WinShotSnapshotOccupancySignature
    ) {
        // Conditions can change during the delay; re-check before acting.
        guard isWinShotEnabled,
              !isScreenInOrLeavingFullScreen(screenId),
              screenContexts[screenId] != nil else {
            return
        }
        // A delay can end during a window drag or a drag of this display's zone dividers (which
        // passes through intermediate zone sizes), while windows cannot be read reliably (sleep/wake
        // protection), or while the screen model is out of date (a display change is pending):
        // capture nothing, and let the re-check when the drag ends, or the sync after wake or the
        // display change, arm this display afresh.
        if isWindowDragHeld || zoneResizeDragScreenId == screenId
            || sleepWakeProtectionActive || pendingScreenChangeWorkItem != nil {
            winShotAutoSaveScheduler.forget(screenId)
            return
        }
        // Only capture if the occupancy that armed the timer is still current, so an arrangement
        // that changed before the delay elapsed is never saved without actually persisting. Geometry
        // is not compared: the capture reads it fresh, so a geometry change that was not reported
        // (such as a frame Zonogy wrote) is saved rather than lost.
        guard currentSnapshotOccupancySignature(on: screenId) == armedOccupancy else {
            return
        }
        guard isWinShotChangeTrackingEnabled else {
            // Nothing is captured without "after every change", but a saved snapshot of this
            // arrangement (it was opened from the chooser, say) is the one on screen again.
            winShotManager.markLive(snapshotMatching: armedOccupancy, on: screenId)
            return
        }
        // Settled captures are silent: they never change the list an open chooser shows, so nothing
        // pops in while the user is mid-selection (the snapshot appears the next time the chooser
        // opens).
        createWinShotSnapshot(on: screenId, reason: "arrangement-settled", refreshChooser: false)
    }

    /// A display entering full screen hides its arrangement and suspends its change tracking, so
    /// changes whose settle delay had not elapsed would go uncaptured. The zone bookkeeping still
    /// holds the pre-full-screen arrangement at this point, so capture it now; a capture with the
    /// same occupancy signature as the newest snapshot replaces it as usual, refreshing geometry
    /// and remembered sizes the signature does not cover. Native full screen only: it serves the
    /// chooser opening on a natively paused display, and a heuristic pause discovered by a startup
    /// or rescan sweep would capture seeded state that was never an arrangement.
    internal func captureWinShotSnapshotOnFullScreenPauseIfNeeded(on screenId: CGDirectDisplayID) {
        guard isWinShotChangeTrackingEnabled,
              fullScreenTracker.fullScreenWindowInfo(for: screenId)?.isNativeFullScreen == true,
              let signature = currentSnapshotOccupancySignature(on: screenId),
              signatureHasOccupant(signature) else {
            return
        }
        createWinShotSnapshot(on: screenId, reason: "full-screen-entered")
    }

    private func signatureHasOccupant(_ signature: WinShotSnapshotOccupancySignature) -> Bool {
        !signature.tiledWindowIdsByZoneIndex.isEmpty || signature.floatingZoneWindowId != nil
    }
}
