/// Captures application windows and coordinates their initial or restored placement.
import AppKit

extension AppController: WindowCapturePipelineDelegate {
    func capturePipeline(_ pipeline: WindowCapturePipeline, shouldManage application: NSRunningApplication) -> Bool {
        shouldManage(application: application)
    }

    @discardableResult
    internal func captureWindows(
        for application: NSRunningApplication,
        notifyDelegate: Bool,
        allowExisting: Bool
    ) -> [ManagedWindow] {
        let request = WindowCapturePipeline.CaptureRequest(
            application: application,
            notifyDelegate: notifyDelegate,
            allowExisting: allowExisting
        )
        return capturePipeline.capture(request)
    }

    func windowCreationFailedRetryNeeded(forPid pid: pid_t) {
        if shouldIgnoreDueToSleepWake(event: "windowCreationFailedRetryNeeded(pid: \(pid))") {
            return
        }
        // Transient AX/WindowServer gaps can make a new window temporarily unmanageable;
        // schedule a retry to attempt capturing windows for this PID again.
        let bundleId = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        Logger.debug("Scheduling capture retry for pid \(pid) after transient window capture failure")
        capturePipeline.requestRetry(forPid: pid, bundleId: bundleId)
    }

    // MARK: - Placement after capture

    func windowController(_ controller: WindowController, didCaptureExternalWindow window: ManagedWindow) {
        completeLaunch(showing: window)
        if shouldIgnoreDueToSleepWake(event: "didCaptureExternalWindow(\(window.windowId))") {
            return
        }
        // A window of a hidden application (launched hidden, say) is minimized rather than placed.
        // Requested at once, the minimize also keeps a recovery pass from placing the window.
        if let application = NSRunningApplication(processIdentifier: window.backing.pid), application.isHidden {
            handleApplicationHidden(application)
            return
        }
        if handleCapturedWindowForUnmanagedWindowEdgeDrag(window) {
            return
        }
        if let restored = controller.consumeRestoredPendingPruneEntry(for: window.windowId),
           placeRestoredDeferredPruneWindowIfPossible(window, restored: restored) {
            reconcileCapturedFrontmostWindowIfNeeded(window)
            focusExplicitlyUnminimizedWindowIfNeeded(
                originalWindowId: window.windowId,
                resolvedWindowId: window.windowId,
                reason: "capture-restored-placement"
            )
            return
        }
        closeVanishedWindowsBeforePlacing(window)
        // Closing those windows can settle this one already: a native-tab rebind adopts its
        // backing (dropping this record), or a full-screen exit places it.
        guard windowController.window(withId: window.windowId) != nil, !window.isPlacedInZone else {
            return
        }
        windowPlacementManager.placeNewWindow(window)
        reconcileCapturedFrontmostWindowIfNeeded(window)
        focusExplicitlyUnminimizedWindowIfNeeded(
            originalWindowId: window.windowId,
            resolvedWindowId: window.windowId,
            reason: "capture-placement"
        )
    }

    /// Closes the application's windows that are gone but not yet reported closed (see
    /// `stageClosedWindowsWithoutLiveFrame`) before placing its new window: their zones empty and are
    /// targeted first, so the new window takes the zone the user saw vacated.
    private func closeVanishedWindowsBeforePlacing(_ window: ManagedWindow) {
        let pid = window.backing.pid
        let vanishedWindowIds = windowController.stageClosedWindowsWithoutLiveFrame(forPid: pid, excluding: window.windowId)
        guard !vanishedWindowIds.isEmpty else {
            return
        }
        Logger.debug(
            "Closing window(s) \(vanishedWindowIds) of pid \(pid), without a live WindowServer frame, before placing window \(window.windowId)"
        )
        // The new window fills the emptied zone next, so the Launcher does not auto-show there.
        withLauncherAutoShowSuppressed {
            handleDestroyedWindows(
                vanishedWindowIds,
                reason: "closed-before-new-window",
                retarget: true,
                shouldSync: false
            )
        }
    }

    private func reconcileCapturedFrontmostWindowIfNeeded(_ window: ManagedWindow) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == window.backing.pid else {
            return
        }

        setCurrentFrontmostManagedWindowId(window.windowId, reason: "captured-frontmost")
        refreshResizeHandles()
    }

    /// Puts a window restored from deferred-prune state back into the zone it held, if that zone
    /// still exists and is empty. A window that left a floating zone and now fills that display
    /// takes the display over instead. Returns false to leave the window to normal placement.
    private func placeRestoredDeferredPruneWindowIfPossible(
        _ window: ManagedWindow,
        restored entry: PendingPrunedWindowStore.Entry
    ) -> Bool {
        guard let destination = entry.preferredDestination,
              destinationExists(destination),
              occupant(of: destination) == nil else {
            return false
        }

        // A floating restore leaves the window where it is, so it applies only to a window that came
        // back where it left (the restore has just re-read its frame), on the display it is booked on
        // (displays may have been rearranged meanwhile). One that came back elsewhere, such as Zoom's
        // pre-meeting window turned into the meeting window at the last meeting's frame, is placed
        // like any arriving window instead, unless it now fills the display and takes it over.
        if case .floating = destination {
            guard let stagedFrame = entry.frame,
                  let frame = window.cachedFrame,
                  framesRoughlyEqual(stagedFrame, frame),
                  screenIdForAccessibilityFrame(frame) == destination.screenId else {
                Logger.debug(
                    "Skipping deferred-prune floating restore for window \(window.windowId): it left at \(entry.frame.map { "\($0)" } ?? "nil") on \(screenContextStore.logDescription(for: destination.screenId)) and came back at \(window.cachedFrame.map { "\($0)" } ?? "nil")"
                )
                return collapseToOneZoneIfReturningWindowFillsDisplay(window, on: destination.screenId)
            }
        }

        let zoneDescription = destination.tiledKey.map { "zone \($0.index)" } ?? "floating zone"
        Logger.debug(
            "Restoring deferred-prune window \(window.windowId) to original \(zoneDescription) on \(screenContextStore.logDescription(for: destination.screenId))"
        )
        windowPlacementManager.placeWindow(
            window,
            into: destination,
            floatingPlacement: .currentFrame,
            reason: "deferred-prune-restore"
        )
        // Sync as after any placement (see `placeNewWindow`).
        syncWindowsToZones()
        return true
    }

    func decideNewWindowPlacement(
        _ managed: ManagedWindow,
        targetedZoneKey: ZoneKey?,
        targetedScreenId: CGDirectDisplayID?
    ) -> NewWindowPlacementDecision {
        let originScreenId = detectScreenId(for: managed)
        let originPaused = originScreenId.map { isScreenPausedForFullScreen($0) } ?? false
        let originNative = (originScreenId.map { isNativeFullScreenPause(screenId: $0) }) ?? false
        let targetPaused = targetedScreenId.map {
            isScreenPausedForFullScreen($0) || SpaceQueries.isDisplayShowingFullScreenSpace(displayId: $0) == true
        } ?? false

        let fullScreenOutcome = FullScreenPlacementPolicy.decide(
            originScreenId: originScreenId,
            originIsPausedForFullScreen: originPaused,
            originIsNativeFullScreen: originNative,
            targetedScreenId: targetedScreenId,
            targetIsPausedForFullScreen: targetPaused
        )

        switch fullScreenOutcome {
        case .defer:
            if let originScreenId {
                let screenIndex = screenContextStore.loggingIndex(for: originScreenId)
                Logger.debug(
                    "Deferring placement for window \(managed.windowId) because screen \(screenIndex) is paused for full-screen"
                )
            }
            return .defer
        case .placeAndRestoreNativeFullScreenSpace(let origin):
            let originIndex = screenContextStore.loggingIndex(for: origin)
            if let targetedScreenId {
                let targetIndex = screenContextStore.loggingIndex(for: targetedScreenId)
                Logger.debug(
                    "Partial-pause placement: window \(managed.windowId) opened on native-full-screen screen \(originIndex); " +
                        "routing to targeted zone on screen \(targetIndex)"
                )
            }
            return .placeAndRestoreNativeFullScreenSpace(originScreenId: origin)
        case .proceedNormally:
            break
        }

        // Drag tear-out: Chrome merges kill the dragged window until the drop completes;
        // avoid evicting the sibling that's still in the targeted tiled zone.
        guard let targetedZoneKey = targetedZoneKey else {
            return .placeNormally
        }
        let pid = managed.backing.pid
        guard MouseButtons.isLeftMouseButtonDown() else {
            return .placeNormally
        }
        guard let context = screenContexts[targetedZoneKey.screenId],
              let zone = context.zoneController.zone(at: targetedZoneKey.index),
              let occupantId = zone.occupantWindowId,
              occupantId != managed.windowId,
              let occupant = windowController.window(withId: occupantId),
              occupant.backing.pid == pid else {
            return .placeNormally
        }
        Logger.debug(
            "Deferring placement for window \(managed.windowId) because of active drag tear-out " +
                "targeting zone \(targetedZoneKey.index) on screen \(screenContextStore.loggingIndex(for: targetedZoneKey.screenId))"
        )
        return .defer
    }
}
