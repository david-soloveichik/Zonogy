import Foundation
import AppKit
import ApplicationServices

/// Validation retry callbacks and WindowController delegate bridge (manual moves, resizes, closes).
extension AppController {
    func hasManagedWindows(for pid: pid_t) -> Bool {
        return windowController.allWindows.contains { $0.backing.pid == pid }
    }

    func debugManagedWindowIds(for pid: pid_t) -> [Int] {
        return windowController.allWindows
            .filter { $0.backing.pid == pid }
            .map { $0.windowId }
            .sorted()
    }

    func pruneDestroyedWindowsForPid(_ pid: pid_t) -> [Int] {
        return windowController.pruneDestroyedWindowsForPid(pid)
    }

    func handleDestroyedWindow(
        windowId: Int,
        reason: String,
        retarget: Bool = true,
        shouldSync: Bool = true,
        shouldRefreshWinShotChooser: Bool = true
    ) {
        handleDestroyedWindows(
            [windowId],
            reason: reason,
            retarget: retarget,
            shouldSync: shouldSync,
            shouldRefreshWinShotChooser: shouldRefreshWinShotChooser
        )
    }

    func handleDestroyedWindows(
        _ windowIds: [Int],
        reason: String,
        retarget: Bool
    ) {
        handleDestroyedWindows(
            windowIds,
            reason: reason,
            retarget: retarget,
            shouldSync: true,
            shouldRefreshWinShotChooser: true
        )
    }

    func handleDestroyedWindows(
        _ windowIds: [Int],
        reason: String,
        retarget: Bool,
        shouldSync: Bool,
        shouldRefreshWinShotChooser: Bool
    ) {
        guard !windowIds.isEmpty else { return }

        for windowId in windowIds {
            recentUserMinimizeTracker.clearMark(windowId: windowId)
            performWindowLayoutRemovalPreSyncCleanup(
                windowId: windowId,
                reason: reason,
                retarget: retarget,
                notifyFullScreenTrackerOfClose: true,
                frontmostReplacementWindowId: nil,
                frontmostReason: "window-destroyed:\(windowId)",
                sizeClearReason: "destroyed-window"
            )
        }

        if shouldRefreshWinShotChooser, let chooserScreenId = winShotChooserController.currentScreenId {
            refreshWinShotChooserIfNeeded(for: chooserScreenId)
        }

        if shouldSync {
            syncWindowsToZones()
        }

        for windowId in windowIds {
            performWindowLayoutRemovalPostSyncCleanup(windowId: windowId, reason: "close")
        }
    }

    private func performWindowLayoutRemovalPreSyncCleanup(
        windowId: Int,
        reason: String,
        retarget: Bool,
        notifyFullScreenTrackerOfClose: Bool,
        frontmostReplacementWindowId: Int?,
        frontmostReason: String,
        sizeClearReason: String
    ) {
        if let workItem = fullScreenCheckWorkItemsByWindowId.removeValue(forKey: windowId) {
            workItem.cancel()
        }

        if notifyFullScreenTrackerOfClose {
            if let managed = windowController.window(withId: windowId) {
                fullScreenElementCache.removeValue(forKey: AccessibilityElementKey(element: managed.backing.element))
                notifyFullScreenTrackerOfWindowClose(
                    cgWindowId: CGWindowID(managed.backing.cgWindowId),
                    pid: managed.backing.pid
                )
            } else {
                notifyFullScreenTrackerOfWindowClose(windowId: windowId)
            }
        }

        if currentFrontmostManagedWindowId == windowId {
            setCurrentFrontmostManagedWindowId(frontmostReplacementWindowId, reason: frontmostReason)
        }

        // If the window is staged for deferred prune, keep its remembered sizes alive — a
        // false-positive detection followed by restore would otherwise lose user state. The sizes
        // are cleared when the pending-prune entry is permanently discarded (see
        // windowController(_:didDiscardPendingPrunedWindowIds:reason:)).
        if !windowController.hasPendingPrunedEntry(forWindowId: windowId) {
            _ = clearRememberedManualResizeSize(for: windowId, reason: sizeClearReason)
            floatingZoneCoordinator.clearRememberedSize(for: windowId)
        }
        selfResizeSnapDebouncer.clear(windowId: windowId)

        removeWindowFromAllZones(windowId: windowId, reason: reason, retarget: retarget)

        // WinShot: Remove any snapshots containing this window
        winShotManager.removeSnapshotsContaining(windowId: windowId)
    }

    private func performWindowLayoutRemovalPostSyncCleanup(windowId: Int, reason: String) {
        clearRevealModeForWindow(windowId: windowId, transitionToRest: false, reason: reason)
        activeFitClearSuppressionForWindow(windowId)
    }

    /// Resolves the frontmost managed window id used for resize-handle/CmdTab behavior.
    /// We only trust focus-change notifications from the currently frontmost app and
    /// preserve the last known managed focus across transient AX nil-focus failures.
    private func resolveFrontmostManagedWindowId(pid: pid_t, focusedWindowId: Int?) -> Int? {
        let frontmostPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard frontmostPid == pid else {
            return currentFrontmostManagedWindowId
        }

        if let focusedWindowId {
            return focusedWindowId
        }

        if let focusedManaged = windowController.focusedWindowIfTracked(pid: pid) {
            return focusedManaged.windowId
        }

        if let previousId = currentFrontmostManagedWindowId,
           let previousManaged = windowController.window(withId: previousId),
           previousManaged.backing.pid == pid,
           (previousManaged.zoneIndex != nil || isWindowInFloatingZone(previousId)) {
            return previousId
        }

        return nil
    }

    // MARK: - WindowControllerDelegate

    func windowController(
        _ controller: WindowController,
        shouldIgnoreAXNotification notification: String
    ) -> Bool {
        if !sleepWakeProtectionActive, notification == axDestroyedNotification {
            _ = enterLoginWindowProtectionIfFrontmost(reason: "AXUIElementDestroyed")
        }
        return shouldIgnoreDueToSleepWake(event: "AX notification \(notification)")
    }

    func windowController(
        _ controller: WindowController,
        didDeferPruneForPidValidation pid: pid_t
    ) {
        guard pendingPrunePidValidationRequests.insert(pid).inserted else {
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingPrunePidValidationRequests.remove(pid)

            if self.shouldIgnoreDueToSleepWake(event: "deferredPrunePidValidation(pid: \(pid))") {
                return
            }
            guard self.hasManagedWindows(for: pid) else {
                return
            }

            Logger.debug("Running PID-scoped validation for pid \(pid) after deferred prune decision")
            _ = self.validationRetryManager.validateWindowsForApplication(
                pid: pid,
                trigger: .deferredPrune
            )
        }
    }

    func windowFocusChanged(pid: pid_t, focusedWindowId: Int?) {
        // AX focus notifications can fire after screens go to sleep; ignore them to
        // avoid incorrect pruning of windows when AX APIs return transient errors.
        if shouldIgnoreDueToSleepWake(event: "windowFocusChanged(pid: \(pid))") {
            return
        }

        let activitySuppressed = isActivityRecordingSuppressed()
        if focusedWindowId == nil || activitySuppressed {
            let bundleId = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "unknown"
            if let windowId = focusedWindowId,
               let managed = windowController.window(withId: windowId) {
                let resolvedScreenId = managed.screenDisplayId ?? detectScreenId(for: managed)
                let screenDescription = resolvedScreenId.map { screenContextStore.logDescription(for: $0) } ?? "unknown-screen"
                let zoneDescription = managed.zoneIndex.map(String.init) ?? "none"
                let floatingDescription = isWindowInFloatingZone(windowId) ? "floating" : "not-floating"
                Logger.debug(
                    "windowFocusChanged: pid \(pid) (bundle: \(bundleId)) focusedWindowId=\(windowId) zone=\(zoneDescription) floating=\(floatingDescription) \(screenDescription) (activitySuppressed: \(activitySuppressed))"
                )
            } else {
                Logger.debug(
                    "windowFocusChanged: pid \(pid) (bundle: \(bundleId)) focusedWindowId=nil (activitySuppressed: \(activitySuppressed))"
                )
            }
        }

        if focusedWindowId == nil || activitySuppressed {
            cancelPendingWindowActivityRecord()
        }

        // Cancel the Launcher if focus shifts to a managed window in a zone (tiled or floating).
        if let windowId = focusedWindowId,
           let managed = windowController.window(withId: windowId),
           (managed.zoneIndex != nil || isWindowInFloatingZone(windowId)) {
            cancelLauncherForFocusShift()
            exitPinnedResizeBarMode(reason: "managed-window-focus")

            // Something outside Zonogy may have raised a window parked behind a full-screen
            // Space (another launcher, a notification); treat it like a restored minimized
            // window. Skipped while activity is suppressed (Zonogy's own bulk operations).
            if !activitySuppressed {
                rescueWindowRaisedFromBehindFullScreen(managed)
            }
        }

        // When focus changes in an application, validate its windows
        // This catches window closures that didn't fire destroy notifications
        _ = validationRetryManager.validateWindowsForApplication(pid: pid, trigger: .focusChanged)

        // Skip focus-driven frame reasserts (Sticky Resize restore, ActiveFit reveal/rest) when the
        // focused window was just moved by its own application: repositioning it right away can
        // fight app-managed moves that are still settling. Skip them also while the application is
        // in the background: focus moving among its own windows (as when it closes a panel on
        // losing activation) makes none of them active, and its activation, which can arrive after
        // its first focus change, runs them for it. Skip them too while a window of the application
        // that Zonogy does not track is being dragged (a native tab, say): focus follows the drag over
        // the application's windows, and a tab dropped into one of them is reported only after the
        // release, at the frame that window had then; moving windows meanwhile could keep Zonogy from
        // recognizing the merge.
        if let focusedWindowId, windowController.isExternallyMovingRecently(windowId: focusedWindowId) {
            Logger.debug("Skipping focus-driven frame reasserts for window \(focusedWindowId); moved externally")
        } else if pid != NSWorkspace.shared.frontmostApplication?.processIdentifier {
            Logger.debug("Skipping focus-driven frame reasserts for pid \(pid); not the frontmost application")
        } else if isUntrackedWindowDragActive(pid: pid) {
            Logger.debug("Skipping focus-driven frame reasserts for pid \(pid); one of its untracked windows is being dragged")
        } else {
            handleManualResizeFocusChange(pid: pid)
            handleActiveFitFocusChange(pid: pid)
        }
        handleFloatingZoneFocusChange(pid: pid, focusedWindowId: focusedWindowId)

        // Record window activity for launcher recency ordering
        // Skip during activity suppression to avoid twitchy recordings during floating zone/WinShot operations
        if let windowId = focusedWindowId, !activitySuppressed {
            recordActiveWindowForHistoryDebounced(windowId: windowId, pid: pid, reason: "focus-changed")
        }

        // Track frontmost managed window for CmdTab initial selection and resize-handle
        // overlap avoidance. Ignore stale background-app focus events and tolerate
        // transient AX nil-focus failures for the frontmost app.
        let resolvedFrontmostId = resolveFrontmostManagedWindowId(
            pid: pid,
            focusedWindowId: focusedWindowId
        )
        setCurrentFrontmostManagedWindowId(resolvedFrontmostId, reason: "focus-changed:pid=\(pid)")

        // Resize-handle visibility depends on which managed window is active.
        // Refresh on focus changes so the UI updates immediately.
        refreshResizeHandles()

        runFocusedWindowCheck()
    }

    func placeholderCloseRequested(screenId: CGDirectDisplayID, zoneIndex: Int) {
        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug("Placeholder close requested for zone \(zoneIndex) on screen \(screenIndex)")

        // UnderCovers: when this screen has exactly one tiling zone (zone 1) and it is empty,
        // treat the close button as a temporary put-away of the placeholder instead of removing the zone.
        if placeholderButtonMode(for: screenId, zoneIndex: zoneIndex) == .underCovers {
            Logger.debug("Placeholder close mapped to UnderCovers put-away on screen \(screenIndex)")
            beginUnderCoversIfEligible(on: screenId, zoneIndex: zoneIndex, reason: "placeholder-close")
            return
        }

        // Defer zone removal to the next run loop tick. Zone removal triggers a sync that can close
        // and recreate placeholder windows; doing that while AppKit is still unwinding the click
        // tracking can leave the UI in a flaky state.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            _ = self.performRemoveZone(at: zoneIndex, on: screenId, announce: false)
        }
    }

    func placeholderActivated(screenId: CGDirectDisplayID, zoneIndex: Int, isDoubleClick: Bool) {
        if isScreenPausedForFullScreen(screenId) {
            Logger.debug("Placeholder activated on full-screen screen \(screenContextStore.loggingIndex(for: screenId)); ignoring")
            return
        }
        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug("Placeholder activated for zone \(zoneIndex) on screen \(screenIndex) (doubleClick: \(isDoubleClick))")
        let trigger: String? = (isDoubleClick && !cmdTabController.isActive) ? "placeholder-double-click" : nil
        // A double-click's first click already flashed; its second click opens the Launcher without
        // re-flashing so the placeholder border confirms the target only once.
        activateZoneFromPlaceholder(screenId: screenId, zoneIndex: zoneIndex, launcherTrigger: trigger, flashTarget: !isDoubleClick)
    }

    func placeholderSearchPillClicked(screenId: CGDirectDisplayID, zoneIndex: Int) {
        if isScreenPausedForFullScreen(screenId) {
            Logger.debug("Placeholder search pill clicked on full-screen screen \(screenContextStore.loggingIndex(for: screenId)); ignoring")
            return
        }
        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug("Placeholder search pill clicked for zone \(zoneIndex) on screen \(screenIndex)")
        activateZoneFromPlaceholder(screenId: screenId, zoneIndex: zoneIndex, launcherTrigger: "placeholder-search-pill")
    }

    func placeholderPressEnded() {
        // The click raised the placeholder's panel, possibly above a window that was in
        // front until now. The window server applies that raise asynchronously and no
        // in-process event marks its completion (a next-turn snapshot after mouse-up still
        // saw the old order in testing), so re-check shortly after the release.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.schedulePlaceholderPassThroughRefresh(reason: "placeholder-press-ended")
        }
    }

    /// Shared activation flow for placeholder mouse-down and placeholder search-pill click:
    /// retargets the placeholder's zone, flashes the border, promotes an overlapping floating
    /// occupant, and (if `launcherTrigger` is non-nil) opens the Launcher anchored on the zone.
    private func activateZoneFromPlaceholder(
        screenId: CGDirectDisplayID,
        zoneIndex: Int,
        launcherTrigger: String?,
        flashTarget: Bool = true
    ) {
        enterPinnedResizeBarMode(on: screenId, reason: "placeholder-activated")
        let key = zoneKey(for: screenId, index: zoneIndex)
        retargetForUserGesture(.tiled(key), reason: "placeholder-activated", openingLauncherWith: launcherTrigger, flashTarget: flashTarget) {
            // The border flash is driven by the retarget itself (see `retargetForUserGesture`).
            // Retargeting happens first so placeWindow sees the zone as targeted and triggers
            // the normal retarget-after-fill logic per spec.
            self.promoteOverlappingFloatingOccupantIntoZone(screenId: screenId, zoneIndex: zoneIndex)
        }
    }

    private func promoteOverlappingFloatingOccupantIntoZone(
        screenId: CGDirectDisplayID,
        zoneIndex: Int
    ) {
        guard let occupant = promotableFloatingZoneOccupant(on: screenId),
              let context = screenContexts[screenId],
              let zone = context.zoneController.zone(at: zoneIndex),
              isZoneEffectivelyEmpty(zone),
              let occupantFrame = windowController.actualFrameInAccessibilityCoordinates(for: occupant) else {
            return
        }
        let zoneFrame = context.descriptor.screenToAccessibility(zone.frame)
        guard FloatingZoneOverlapPolicy.overlapsZoneFrame(
            floatingFrame: occupantFrame,
            zoneFrame: zoneFrame
        ) else {
            return
        }
        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug("Promoting floating zone occupant \(occupant.windowId) into zone \(zoneIndex) on screen \(screenIndex) (placeholder-activated)")
        // Explicit floating→tile promotion: don't retarget on removal of the floating source.
        windowPlacementManager.placeWindow(
            occupant,
            into: .tiled(zoneKey(for: screenId, index: zoneIndex)),
            reason: "placeholder-activated-promotion",
            forceRetargetAfterFill: false
        )
    }

    func zoneIndicatorActivated(_ key: ZoneKey, wasAlreadyTargeted: Bool, isDoubleClick: Bool) {
        if isScreenPausedForFullScreen(key.screenId) {
            Logger.debug("Zone indicator activated on full-screen screen \(screenContextStore.loggingIndex(for: key.screenId)); ignoring")
            return
        }
        let screenIndex = screenContextStore.loggingIndex(for: key.screenId)
        Logger.debug("Zone indicator activated for zone \(key.index) on screen \(screenIndex) (wasAlreadyTargeted: \(wasAlreadyTargeted), isDoubleClick: \(isDoubleClick))")
        let trigger: String? = ((isDoubleClick || wasAlreadyTargeted) && !cmdTabController.isActive) ? "indicator-clicked" : nil
        retargetForUserGesture(.tiled(key), reason: "indicator-clicked", openingLauncherWith: trigger, flashTarget: !isDoubleClick)
    }

    func floatingZoneIndicatorActivated(screenId: CGDirectDisplayID, wasAlreadyTargeted: Bool, isDoubleClick: Bool) {
        if isScreenPausedForFullScreen(screenId) {
            Logger.debug("Floating indicator activated on full-screen screen \(screenContextStore.loggingIndex(for: screenId)); ignoring")
            return
        }
        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug("Floating zone indicator activated on screen \(screenIndex) (wasAlreadyTargeted: \(wasAlreadyTargeted), isDoubleClick: \(isDoubleClick))")
        let trigger: String? = ((isDoubleClick || wasAlreadyTargeted) && !cmdTabController.isActive) ? "floating-indicator-clicked" : nil
        retargetForUserGesture(.floating(screenId: screenId), reason: "floating-indicator-clicked", openingLauncherWith: trigger, flashTarget: !isDoubleClick)
    }

    // MARK: - AddZoneIndicatorManagerDelegate

    func addZoneIndicatorManager(_ manager: AddZoneIndicatorManager, didClickIndicatorFor pill: AddZonePillKey) {
        if isScreenPausedForFullScreen(pill.screenId) {
            Logger.debug("Add zone indicator clicked on full-screen screen \(screenContextStore.loggingIndex(for: pill.screenId)); ignoring")
            return
        }
        let screenIndex = screenContextStore.loggingIndex(for: pill.screenId)
        Logger.debug("Add zone indicator clicked on screen \(screenIndex) (\(pill.side.rawValue) side)")
        addZone(on: pill.screenId, side: pill.side)
    }

    func windowWillClose(windowId: Int) {
        pendingExplicitUnminimizeFocusWindowIds.remove(windowId)
        if shouldIgnoreDueToSleepWake(event: "windowWillClose(\(windowId))") {
            return
        }
        Logger.debug("Window \(windowId) will close")

        handleDestroyedWindow(windowId: windowId, reason: "delegate-will-close")
    }

    func windowDidMiniaturize(windowId: Int) {
        pendingExplicitUnminimizeFocusWindowIds.remove(windowId)
        if shouldIgnoreDueToSleepWake(event: "windowDidMiniaturize(\(windowId))") {
            return
        }
        Logger.debug("Window \(windowId) did miniaturize")
        clearOnScreenTracking(ofMinimizedWindow: windowId)
        // This notification fires once the minimize animation completes and the window has
        // left the on-screen window list; a pass-through refresh that ran during the
        // animation punched a hole over the window that is now stale. Must precede the
        // suppression return below: programmatic minimizes suppress this event and skip
        // the sync whose refresh would otherwise heal the hole.
        schedulePlaceholderPassThroughRefresh(reason: "window-miniaturized")
        let managed = windowController.window(withId: windowId)

        if let managed, isEventSuppressed(windowId: managed.windowId, event: .miniaturized) {
            Logger.debug("Miniaturize notification suppressed for window \(managed.windowId)")
            return
        }

        // An unsuppressed miniaturize is a user minimize (Zonogy's own minimizes via the
        // shortcuts also land here, refreshing their marks; suppressed programmatic ones
        // returned above). Mark it so CmdTab's initial selection skips the window.
        recentUserMinimizeTracker.recordUserMinimize(windowId: windowId)

        // Gesture teardown (manual drag session, tracking, conversion) happens inside
        // removeWindowFromAllZones; a cursor-driven row drag of this window survives — row
        // drops handle minimized windows.
        removeWindowFromAllZones(windowId: windowId, reason: "delegate-did-miniaturize", retarget: true)
        // Sync handles floating zone promotion automatically
        syncWindowsToZones()

        clearRevealModeForWindow(windowId: windowId, transitionToRest: false, reason: "miniaturize")
        activeFitClearSuppressionForWindow(windowId)
    }

    /// Forgets what Zonogy tracks only for a window on screen: its frontmost-window record, a
    /// pending snap back to its zone after a manual resize, and its self-resize debounce. Runs
    /// for every minimize, including Zonogy's own and those a sync pass finds went unhandled.
    internal func clearOnScreenTracking(ofMinimizedWindow windowId: Int) {
        if currentFrontmostManagedWindowId == windowId {
            setCurrentFrontmostManagedWindowId(nil, reason: "window-miniaturize:\(windowId)")
        }
        manualResizeDetachedWindowIds.remove(windowId)
        selfResizeSnapDebouncer.clear(windowId: windowId)
    }

    func windowDidDeminiaturize(windowId: Int) {
        recentUserMinimizeTracker.clearMark(windowId: windowId)
        windowController.window(withId: windowId).map(completeLaunch(showing:))
        if shouldIgnoreDueToSleepWake(event: "windowDidDeminiaturize(\(windowId))") {
            pendingExplicitUnminimizeFocusWindowIds.remove(windowId)
            return
        }
        Logger.debug("Window \(windowId) did deminiaturize")
        if isEventSuppressed(windowId: windowId, event: .deminiaturized) {
            Logger.debug("Deminiaturize notification suppressed for window \(windowId)")
            pendingExplicitUnminimizeFocusWindowIds.remove(windowId)
            // Each unminimize lands its window in front, so re-focus the restore's active window
            // after each one to keep it on top.
            if var pending = pendingRestoreRaise, pending.pendingWindowIds.remove(windowId) != nil {
                if let active = windowController.window(withId: pending.activeWindowId) {
                    raiseWindow(active)
                    Logger.debug("Re-focused restore active window \(pending.activeWindowId) after unminimize of window \(windowId)")
                }
                pendingRestoreRaise = pending.pendingWindowIds.isEmpty ? nil : pending
            }
            return
        }
        // A non-suppressed deminiaturize for a window we just programmatically minimized
        // is the signal of a placement-driven minimize/unminimize loop (e.g., a launching
        // app re-unminimizing windows from its own queue). Feed the guard so subsequent
        // synchronous minimizes route through the deferred queue and break the loop.
        if minimizeLoopGuard.recordExternalDeminiaturize(windowId: windowId) {
            Logger.debug(
                "Minimize loop suspected: routing future programmatic minimizes through deferred queue for ~3s (triggered by window \(windowId))"
            )
        }
        guard let managed = windowController.window(withId: windowId) else {
            focusExplicitlyUnminimizedWindowIfNeeded(
                originalWindowId: windowId,
                resolvedWindowId: windowId,
                reason: "deminiaturize-missing-managed"
            )
            return
        }
        // A window already in a zone (its restore ran suppressed, and the suppression expired
        // before this notification arrived) is not a new arrival.
        if !managed.isPlacedInZone {
            windowPlacementManager.placeNewWindow(managed)
        }
        focusExplicitlyUnminimizedWindowIfNeeded(
            originalWindowId: windowId,
            resolvedWindowId: windowId,
            reason: "deminiaturize-placement"
        )
    }

    func windowDidAdoptNativeTabOnDeminiaturize(originalWindowId: Int, adoptedWindowId: Int) {
        recentUserMinimizeTracker.clearMark(windowId: originalWindowId)
        recentUserMinimizeTracker.clearMark(windowId: adoptedWindowId)
        if shouldIgnoreDueToSleepWake(event: "windowDidAdoptNativeTabOnDeminiaturize(\(originalWindowId)->\(adoptedWindowId))") {
            pendingExplicitUnminimizeFocusWindowIds.remove(originalWindowId)
            pendingExplicitUnminimizeFocusWindowIds.remove(adoptedWindowId)
            return
        }
        focusExplicitlyUnminimizedWindowIfNeeded(
            originalWindowId: originalWindowId,
            resolvedWindowId: adoptedWindowId,
            reason: "native-tab-deminiaturize-adoption"
        )
    }

    func windowController(
        _ controller: WindowController,
        didCollapseNativeTabSourceWindow sourceWindowId: Int,
        into destinationWindowId: Int
    ) {
        performWindowLayoutRemovalPreSyncCleanup(
            windowId: sourceWindowId,
            reason: "native-tab-source-collapse",
            retarget: true,
            notifyFullScreenTrackerOfClose: false,
            frontmostReplacementWindowId: destinationWindowId,
            frontmostReason: "native-tab-source-collapse",
            sizeClearReason: "native-tab-source-collapse"
        )

        if let chooserScreenId = winShotChooserController.currentScreenId {
            refreshWinShotChooserIfNeeded(for: chooserScreenId)
        }

        syncWindowsToZones()
        performWindowLayoutRemovalPostSyncCleanup(windowId: sourceWindowId, reason: "native-tab-source-collapse")
    }

    private func focusExplicitlyUnminimizedWindowIfNeeded(
        originalWindowId: Int,
        resolvedWindowId: Int,
        reason: String
    ) {
        let originalWasPending = pendingExplicitUnminimizeFocusWindowIds.remove(originalWindowId) != nil
        let resolvedWasPending = resolvedWindowId != originalWindowId
            ? pendingExplicitUnminimizeFocusWindowIds.remove(resolvedWindowId) != nil
            : false
        guard originalWasPending || resolvedWasPending else {
            return
        }

        guard let managed = windowController.window(withId: resolvedWindowId) else {
            Logger.debug("Explicit unminimize focus skipped: resolved window \(resolvedWindowId) is no longer managed (\(reason))")
            return
        }

        recordActiveWindowForHistory(windowId: managed.windowId, reason: "explicit-unminimize-focus")
        if managed.isInFloatingZone {
            activateFloatingZoneWindow(managed, reason: reason)
        } else {
            raiseWindow(managed)
        }
        Logger.debug("Focused explicitly unminimized window \(managed.windowId) (\(reason))")
    }

    func windowManualResizeDidEnd(windowId: Int, screenId: CGDirectDisplayID?, frame: CGRect, mouse: MouseButtons.Snapshot) {
        if shouldIgnoreDueToSleepWake(event: "windowManualResizeDidEnd(\(windowId))") {
            return
        }
        if shouldSuppressManualMoveHandling(windowId: windowId, event: "resize") {
            return
        }
        defer {
            // AX focus notifications can lag during edge drags; force this resize event's
            // window into the overlap computation so handles update immediately.
            refreshResizeHandles(frontmostWindowIdOverride: windowId)
        }
        // The resize may have changed the arrangement WinShot records (the floating window's
        // frame, or a tiled window's Sticky Resize size).
        defer { evaluateWinShotAutoSave() }

        guard let managed = windowController.window(withId: windowId) else {
            manualResizeDetachedWindowIds.remove(windowId)
            return
        }

        if isFullScreenTransitionResize(managed: managed, screenId: screenId, frame: frame) {
            Logger.debug("Window \(windowId) resize is a full-screen transition; not treating as a manual resize")
            return
        }

        if managed.isInFloatingZone {
            floatingZoneCoordinator.rememberSize(for: windowId, size: frame.size)
        }

        if collapseToOneZoneIfWindowFillsDisplay(windowId: windowId) {
            return
        }

        guard let zoneIndex = managed.zoneIndex else {
            Logger.debug("Window \(windowId) manual resize ended outside tiled zone; ignoring snapback tracking")
            manualResizeDetachedWindowIds.remove(windowId)
            return
        }

        let resolvedScreenId: CGDirectDisplayID? = {
            if let screenId {
                return screenId
            }
            return managed.screenDisplayId ?? detectScreenId(for: managed)
        }()

        if handleSelfResizeSnapIfNeeded(
            managed: managed,
            screenId: resolvedScreenId,
            zoneIndex: zoneIndex,
            reportedFrame: frame,
            mouse: mouse
        ) {
            return
        }

        manualResizeDetachedWindowIds.insert(windowId)
        rememberManualResizeSize(for: windowId, size: frame.size, reason: "manual-resize-end")

        if let resolvedScreenId {
            let screenIndex = screenContextStore.loggingIndex(for: resolvedScreenId)
            Logger.debug("Window \(windowId) manual resize ended in zone \(zoneIndex) on screen \(screenIndex); deferring snapback until another managed window on this display becomes active or its zones change")
        } else {
            Logger.debug("Window \(windowId) manual resize ended in zone \(zoneIndex) on unknown screen; deferring snapback until another managed window on this display becomes active or its zones change")
        }
    }

    /// True when a non-programmatic resize is actually a native full-screen transition, whose
    /// sizes are macOS's rather than the user's. Treating these as manual resizes would detach the
    /// window and, with Sticky Resize, remember the full-screen size as the user's chosen one.
    ///
    /// The tracker's full-screen window is the transition itself (the entry once the tracker has
    /// latched, and the exit animation, which runs while the window is still tracked). The entry's
    /// first resizes precede the tracker's debounce, so they are recognized by geometry — a frame
    /// spanning the display's width or height (Split View spans only the height) — and confirmed
    /// by the window itself claiming full screen: its `AXFullScreen`, already true then, or the
    /// configured non-native heuristic. The geometry pre-filter keeps those AX reads off the hot
    /// path of ordinary edge-drag resizes; an unreadable frame (`.zero`) is checked directly.
    private func isFullScreenTransitionResize(
        managed: ManagedWindow,
        screenId: CGDirectDisplayID?,
        frame: CGRect
    ) -> Bool {
        if isTrackedFullScreenWindow(managed) {
            return true
        }
        let resolvedScreenId = screenId ?? managed.screenDisplayId ?? detectScreenId(for: managed)
        guard let resolvedScreenId, let descriptor = descriptor(for: resolvedScreenId) else {
            return false
        }
        let displayBounds = descriptor.cocoaBounds
        guard frame == .zero || frame.width >= displayBounds.width || frame.height >= displayBounds.height else {
            return false
        }
        if FullScreenTracker.isWindowFullScreen(element: managed.backing.element) {
            return true
        }
        return shouldTreatAXUnknownWindowAsFullScreen(
            element: managed.backing.element,
            bundleIdentifier: NSRunningApplication(processIdentifier: managed.backing.pid)?.bundleIdentifier,
            screenDisplayId: resolvedScreenId
        )
    }

    private func handleSelfResizeSnapIfNeeded(
        managed: ManagedWindow,
        screenId: CGDirectDisplayID?,
        zoneIndex: Int,
        reportedFrame: CGRect,
        mouse: MouseButtons.Snapshot
    ) -> Bool {
        guard shouldSnapToZoneOnSelfResize(managed: managed) else {
            return false
        }

        guard let screenId,
              let context = screenContexts[screenId],
              let descriptor = descriptor(for: screenId),
              let zone = context.zoneController.zone(at: zoneIndex) else {
            return false
        }

        let isAlreadyDetached = manualResizeDetachedWindowIds.contains(managed.windowId)

        // Judged by the pointer as it was when handling of this resize began: a held left button,
        // or a just-released one with the cursor at the window's border, means a user edge drag,
        // so keep Sticky Resize tracking updated.
        let cursorPoint = descriptor.cocoaToScreen(CGRect(origin: mouse.location, size: .zero)).origin
        let isLikelyUserResize = WindowResizeHeuristics.isLikelyUserEdgeDragResize(
            cursorPoint: cursorPoint,
            windowFrame: reportedFrame,
            edgeProximity: userResizeEdgeProximityThreshold,
            leftMouseButtonDown: mouse.isLeftButtonDown,
            secondsSinceLeftMouseUp: mouse.secondsSinceLeftButtonUp,
            mouseUpGrace: userResizeMouseUpGraceInterval
        )
        let action = WindowSelfResizePolicy.action(
            isAlreadyDetached: isAlreadyDetached,
            isLikelyUserResize: isLikelyUserResize
        )
        switch action {
        case .updateManualResizeTracking:
            let screenIndex = screenContextStore.loggingIndex(for: screenId)
            Logger.debug(
                "Self-resize snap not applied for window \(managed.windowId) in zone \(zone.index) on screen \(screenIndex) (reason: likely-user-edge-drag)"
            )
            return false
        case .ignoreWhileDetached:
            let screenIndex = screenContextStore.loggingIndex(for: screenId)
            Logger.debug(
                "Self-resize snap skipped for window \(managed.windowId) in zone \(zone.index) on screen \(screenIndex) (reason: manually-detached)"
            )
            return true
        case .snapToZone:
            break
        }

        let targetFrame = frameWithMargin(for: zone, in: context.zoneController)
        guard selfResizeSnapDebouncer.shouldAllow(windowId: managed.windowId, targetFrame: targetFrame) else {
            let screenIndex = screenContextStore.loggingIndex(for: screenId)
            Logger.debug(
                "Self-resize snap debounced for window \(managed.windowId) in zone \(zone.index) on screen \(screenIndex)"
            )
            return true
        }

        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug(
            "Self-resize snap: moving window \(managed.windowId) to zone \(zone.index) on screen \(screenIndex) " +
            "(reported frame \(reportedFrame); before the frame read: cursor \(cursorPoint), " +
            "left mouse up \(String(format: "%.2f", mouse.secondsSinceLeftButtonUp)) s earlier)"
        )
        windowController.moveWindow(managed, to: targetFrame, on: descriptor)
        activeFitHandleAssignmentChange(managed: managed, screenId: screenId, zoneIndex: zoneIndex)
        return true
    }

    private func shouldSnapToZoneOnSelfResize(managed: ManagedWindow) -> Bool {
        guard let bundleId = NSRunningApplication(processIdentifier: managed.backing.pid)?.bundleIdentifier else {
            return false
        }
        return windowController.applicationExceptionPolicy.snapsToZoneOnSelfResize(forBundleIdentifier: bundleId)
    }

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
        if suppressManagedMoveForUnmanagedWindowEdgeDrag(windowId: windowId, frame: finalFrame, event: "move-end") {
            return
        }
        if shouldSuppressManualMoveHandling(windowId: windowId, event: "move-end") {
            return
        }
        // However the drag resolves, it may have changed the arrangement WinShot records (the
        // floating window's frame, or occupancy without a zone sync).
        defer { evaluateWinShotAutoSave() }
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

    func windowAppDrivenMoveDidUpdate(windowId: Int, frame: CGRect) {
        if shouldIgnoreDueToSleepWake(event: "windowAppDrivenMoveDidUpdate(\(windowId))") {
            return
        }
        floatingZoneCoordinator.reconcileOccupantScreenAfterAppDrivenMove(
            windowId: windowId,
            accessibilityFrame: frame
        )
        recaptureIfPlacedWindowMovedOffItsScreen(windowId: windowId, accessibilityFrame: frame)
        collapseToOneZoneIfWindowFillsDisplay(windowId: windowId)
        // The move may have changed the arrangement WinShot records (the floating window's frame).
        evaluateWinShotAutoSave()
    }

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
        if floatingDragHandler.isActive {
            floatingDragHandler.abortDrag()
            cancelTiledFloatingConversionIfNeeded(windowId: windowId, reason: "floating-drag-abort")
            activeFitResumeAfterDrag(windowId: windowId)
            return
        }
        if dragDropCoordinator.currentDragWindowId == windowId {
            // Tear down overlays when the OS/host app ends the drag without a mouse-up.
            dragDropCoordinator.tearDownDragSession()
            syncWindowsToZones()
        }
        activeFitResumeAfterDrag(windowId: windowId)
    }

    func dropWindowIntoFloatingZone(
        _ managed: ManagedWindow,
        from origin: TargetedZoneManager.TargetedDestination?,
        on screenId: CGDirectDisplayID
    ) {
        // A window dragged out of a tiling zone moves as the move shortcut moves it: it swaps with
        // an occupant (taking over its frame), as when dropped onto an occupied tiling zone.
        if origin?.tiledKey != nil {
            moveWindow(managed.windowId, to: .floating(screenId: screenId), reason: "drag-to-floating-zone")
            return
        }
        // Any other drag (a floating window's, or one without a source zone) replaces the
        // occupant, which minimizes.
        let preMoveTarget = targetedZoneManager.targetedDestination
        clearManagedWindowZone(managed)
        assignWindowToFloatingZone(managed, on: screenId, placement: .dropped, reason: "drag-to-floating-zone")
        targetedZoneManager.retargetAfterMovingWindow(
            from: origin,
            to: .floating(screenId: screenId),
            preMoveTarget: preMoveTarget,
            reason: "drag-to-floating-zone"
        )
        syncWindowsToZones(recentlyPlacedInFloatingZone: managed.windowId, explicitlyVacatedZone: nil)
    }

    internal func promoteFloatingDragToZone(windowId: Int, frame: CGRect, originScreenId: CGDirectDisplayID?) {
        promoteFloatingDragToTiledDrag(windowId: windowId, frame: frame, originFloatingScreenId: originScreenId)
    }

    private func promoteFloatingDragToTiledDrag(windowId: Int, frame: CGRect, originFloatingScreenId: CGDirectDisplayID?) {
        guard let managed = windowController.window(withId: windowId) else {
            return
        }
        clearFloatingZone(for: windowId, reason: "control-command-drag")
        activeFitSuspendForDrag(windowId: windowId)
        updateAddZoneIndicatorHighlight(pill: nil)
        updateFloatingIndicatorHighlight(screenId: nil)
        let originScreenId = originFloatingScreenId ?? managed.screenDisplayId ?? detectScreenId(for: managed)
        dragDropCoordinator.beginDragSession(
            windowId: windowId,
            frame: frame,
            originZoneKey: nil,
            originScreenId: originScreenId,
            originatedFromFloating: true
        )
        dragDropCoordinator.updateDragSession(windowId: windowId, frame: frame)
    }

    internal func promoteTiledDragToFloating(
        windowId: Int,
        frame: CGRect,
        originZoneKey: ZoneKey?,
        originScreenId: CGDirectDisplayID?,
        preferredFloatingScreenId: CGDirectDisplayID?
    ) -> Bool {
        guard let managed = windowController.window(withId: windowId),
              !floatingDragHandler.isActive else {
            return false
        }

        let destinationScreenId = preferredFloatingScreenId
            ?? targetedFloatingScreenId
            ?? originZoneKey?.screenId
            ?? originScreenId
            ?? detectScreenId(for: managed)
            ?? activeScreenId()

        let displaced = floatingZoneOccupant(on: destinationScreenId)
        let displacedFrame = displaced.flatMap { captureFloatingScreenFrame(for: $0, on: destinationScreenId) }

        // Clear both sides: zone's record and window's record of the assignment
        if let originKey = originZoneKey,
           let originContext = screenContexts[originKey.screenId] {
            originContext.zoneController.removeWindow(windowId: windowId)
        }
        clearManagedWindowZone(managed)
        // `clearManagedWindowZone` drops ActiveFit suppression. Restore it so
        // releasing the gesture modifiers mid-drag cannot trigger a reveal/rest move
        // while we are still dragging the window.
        activeFitSuspendForDrag(windowId: windowId)

        assignWindowToFloatingZone(
            managed,
            on: destinationScreenId,
            // Mid-drag conversion should preserve the live dragged frame; recentering
            // here causes the window to visibly jump under the cursor.
            placement: .currentFrame,
            reason: "control-command-drag-to-floating"
        )
        // Sync so the vacated zone's placeholder appears immediately, without promoting a
        // floating occupant into it (promotion exception). The conversion itself leaves the
        // target untouched — targeting resolves when the drag ends (the move rule runs at the
        // drop, and a cancelled conversion must leave the target as it was).
        syncWindowsToZones(recentlyPlacedInFloatingZone: windowId, explicitlyVacatedZone: originZoneKey)

        // Store the conversion context BEFORE starting the handler: the first updateDrag can
        // observe that Control-Command was already released and synchronously revert, which
        // must find (and consume) this context — storing it afterwards would leave the window
        // stuck floating with a stale context and no active drag.
        tiledToFloatingDragContexts[windowId] = TiledToFloatingDragContext(
            originZoneKey: originZoneKey,
            originScreenId: originScreenId,
            floatingScreenId: destinationScreenId,
            displacedWindowId: displaced?.windowId,
            displacedWindowFrame: displacedFrame
        )

        floatingDragHandler.beginDrag(
            windowId: windowId,
            originScreenId: destinationScreenId,
            requiresGestureModifiers: true
        )
        floatingDragHandler.updateDrag(frame: frame)

        return true
    }

    func revertFloatingDragToTiled(windowId: Int, frame: CGRect) {
        guard let context = tiledToFloatingDragContexts.removeValue(forKey: windowId),
              let managed = windowController.window(withId: windowId) else {
            return
        }

        // Resume the tiled drag with the origin the reinstatement actually restored; if the
        // origin was taken mid-conversion, the drag continues sourceless (its drop then places
        // or swaps like a tear-out drag instead of clobbering the origin's new occupant).
        let restoredOriginKey = reinstateWindowFromFloatingContext(
            windowId: windowId,
            context: context,
            managed: managed,
            reason: "control-command-release"
        )

        dragDropCoordinator.beginDragSession(
            windowId: windowId,
            frame: frame,
            originZoneKey: restoredOriginKey,
            originScreenId: context.originScreenId,
            originatedFromFloating: false
        )
        dragDropCoordinator.updateDragSession(windowId: windowId, frame: frame)
    }

    func windowController(_ controller: WindowController, didCaptureExternalWindow window: ManagedWindow) {
        completeLaunch(showing: window)
        if shouldIgnoreDueToSleepWake(event: "didCaptureExternalWindow(\(window.windowId))") {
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
                shouldSync: false,
                shouldRefreshWinShotChooser: true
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

    func windowController(
        _ controller: WindowController,
        didDiscardPendingPrunedWindowIds windowIds: [Int],
        reason: String
    ) {
        for windowId in windowIds {
            _ = clearRememberedManualResizeSize(for: windowId, reason: "pending-prune-discarded-\(reason)")
            floatingZoneCoordinator.clearRememberedSize(for: windowId)
        }
    }

    /// Puts a window restored from deferred-prune state back into the zone it held, if that zone
    /// still exists and is empty. Returns false to leave the window to normal placement.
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
        // like any arriving window instead.
        if case .floating = destination {
            guard let stagedFrame = entry.frame,
                  let frame = window.cachedFrame,
                  windowController.framesRoughlyEqual(stagedFrame, frame),
                  screenIdForAccessibilityFrame(frame) == destination.screenId else {
                Logger.debug(
                    "Skipping deferred-prune floating restore for window \(window.windowId): it left at \(entry.frame.map { "\($0)" } ?? "nil") on \(screenContextStore.logDescription(for: destination.screenId)) and came back at \(window.cachedFrame.map { "\($0)" } ?? "nil")"
                )
                return false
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
        return true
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

    func windowDidResize(windowId: Int) {
        if shouldIgnoreDueToSleepWake(event: "windowDidResize(\(windowId))") {
            return
        }
        // Check if this window entered or exited full-screen mode
        queueFullScreenCheck(windowId: windowId)
    }

    func windowElementDidCreate(element: AXUIElement, pid: pid_t) {
        if shouldIgnoreDueToSleepWake(event: "windowElementDidCreate(\(pid))") {
            return
        }
        checkWindowFullScreenState(element: element, pid: pid)
        // A new window of an observed application (e.g. a background app's dialog) can land
        // behind a placeholder or beneath the open Launcher without any focus or sync event.
        schedulePlaceholderPassThroughRefresh(reason: "window-created")
    }

    func windowElementDidResize(element: AXUIElement, pid: pid_t) {
        if shouldIgnoreDueToSleepWake(event: "windowElementDidResize(\(pid))") {
            return
        }
        queueFullScreenCheck(element: element, pid: pid)
    }

    func windowElementDidClose(element: AXUIElement, pid: pid_t) {
        if shouldIgnoreDueToSleepWake(event: "windowElementDidClose(\(pid))") {
            return
        }
        clearUnmanagedWindowEdgeState(for: element, pid: pid, reason: "element-closed")
        let elementKey = AccessibilityElementKey(element: element)
        if let workItem = fullScreenCheckWorkItemsByElement.removeValue(forKey: elementKey) {
            workItem.cancel()
        }
        // A destroyed element can no longer report its CGWindowID; only the full-screen check
        // that cached the element knows which window it was.
        if let cached = fullScreenElementCache.removeValue(forKey: elementKey) {
            Logger.debug("FullScreenTracker: using cached CGWindowID \(cached.cgWindowId) for destroyed element (pid \(pid))")
            notifyFullScreenTrackerOfWindowClose(cgWindowId: cached.cgWindowId, pid: pid)
        }
    }

    func screenDescriptor(for screenId: CGDirectDisplayID) -> ScreenDescriptor? {
        descriptor(for: screenId)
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

    func debugTargetedZoneDescription() -> String? {
        if let floatingScreenId = targetedFloatingScreenId {
            let screenIndex = screenContextStore.loggingIndex(for: floatingScreenId)
            let kind = targetedZoneManager.isFloatingTargetExplicit ? "explicit" : "implicit"
            return "floating zone on screen \(screenIndex) (\(kind))"
        }
        guard let key = targetedZoneManager.targetedZoneKey else {
            return "none"
        }

        let screenIndex = screenContextStore.loggingIndex(for: key.screenId)

        guard let context = screenContexts[key.screenId],
              let zone = context.zoneController.zone(at: key.index) else {
            return "screen \(screenIndex) zone \(key.index) (unavailable)"
        }

        let occupancy = zone.isEmpty ? "empty" : "occupied"
        return "screen \(screenIndex) zone \(key.index) (\(occupancy))"
    }

    func isWindowManagedByActiveFit(windowId: Int) -> Bool {
        activeFitStates[windowId] != nil
    }

    func isZoneResizeDragInProgress() -> Bool {
        return zoneResizeDragInProgress
    }

    internal func currentCursorAccessibilityPoint() -> CGPoint? {
        CoordinateConversion.cocoaToAccessibility(
            point: NSEvent.mouseLocation,
            primaryScreenBounds: windowController.primaryScreenBounds
        )
    }

    internal func resolveAddZoneDropTarget(cursorPoint: CGPoint?) -> AddZonePillKey? {
        guard let cursorPoint else { return nil }
        for (pill, frame) in addIndicatorTracker.hitAreas where frame.contains(cursorPoint) {
            return pill
        }
        return nil
    }

    internal func resolveFloatingDropTarget(cursorPoint: CGPoint?) -> CGDirectDisplayID? {
        guard let cursorPoint else { return nil }
        return EdgePillDragPolicy.floatingTarget(
            at: cursorPoint,
            indicatorHitAreas: floatingIndicatorTracker.hitAreas,
            targetedScreenId: targetedFloatingScreenId
        )
    }

    // MARK: - Empty-zone auto-promotion for floating drags

    internal func resolveEmptyTilingZoneUnderCursor(cursorPoint: CGPoint?) -> ZoneKey? {
        guard let cursorPoint else { return nil }
        for (screenId, context) in screenContexts {
            if isScreenPausedForFullScreen(screenId) { continue }
            let descriptor = context.descriptor
            for zone in context.zoneController.allZones where zone.isEmpty {
                let accessibilityFrame = descriptor.screenToAccessibility(zone.frame)
                if accessibilityFrame.contains(cursorPoint) {
                    return ZoneKey(screenId: screenId, index: zone.index)
                }
            }
        }
        return nil
    }

    internal func presentFloatingDragOverlays() {
        var descriptors: [ZoneOverlayDescriptor] = []
        for (screenId, context) in screenContexts {
            if isScreenPausedForFullScreen(screenId) { continue }
            let descriptor = context.descriptor
            for zone in context.zoneController.allZones {
                let cocoaFrame = descriptor.screenToCocoa(zone.frame)
                descriptors.append(
                    ZoneOverlayDescriptor(
                        key: .tiled(ZoneKey(screenId: screenId, index: zone.index)),
                        cocoaFrame: cocoaFrame,
                        isEmpty: zone.isEmpty
                    )
                )
            }
        }
        floatingDragOverlayManager.present(over: descriptors)
    }

    internal func tearDownFloatingDragOverlays() {
        floatingDragOverlayManager.tearDown()
    }

    internal func updateFloatingDragOverlayHighlight(zoneKey: ZoneKey?) {
        floatingDragOverlayManager.updateHighlight(to: zoneKey.map { .tiled($0) })
    }

    internal func finalizeFloatingDropIntoEmptyZone(windowId: Int, zoneKey: ZoneKey) {
        guard let managed = windowController.window(withId: windowId) else { return }

        // Validate the target zone still exists and is empty before committing.
        guard let context = screenContexts[zoneKey.screenId],
              let zone = context.zoneController.zone(at: zoneKey.index),
              zone.isEmpty else {
            Logger.debug("Auto-promote drop aborted: zone \(zoneKey.index) no longer empty or missing")
            return
        }

        let preMoveTarget = targetedZoneManager.targetedDestination
        let origin = managed.zoneDestination

        clearFloatingZone(for: windowId, reason: "auto-promote-drop-into-empty-zone")

        if let result = windowPlacementManager.assignWindowFromDrag(
            managed,
            to: zoneKey,
            retargetAfterFill: false
        ) {
            displacedWindowCoordinator.resolve(
                result.displacedWindow,
                preferredScreenId: zoneKey.screenId,
                disposition: .reassign
            )
        }
        targetedZoneManager.retargetAfterMovingWindow(
            from: origin,
            to: .tiled(zoneKey),
            preMoveTarget: preMoveTarget,
            reason: "auto-promote-drop-into-empty-zone"
        )

        syncWindowsToZones()
        Logger.debug("Auto-promoted floating drag: window \(windowId) dropped into empty zone \(zoneKey.index) on screen \(screenContextStore.loggingIndex(for: zoneKey.screenId))")
    }

}

// MARK: - Window activation

extension AppController {
    /// Raises the window to front and activates the application owning it (for `afterActivation`,
    /// see `scheduleWindowRaise`).
    internal func raiseWindow(_ managed: ManagedWindow, afterActivation: (() -> Void)? = nil) {
        let element = managed.backing.element
        let pid = managed.backing.pid
        scheduleWindowRaise(
            pid: pid,
            element: element,
            cgWindowId: managed.backing.cgWindowId,
            reason: "raise-window",
            afterActivation: afterActivation
        )
    }
}

// MARK: - Manual resize snapback

extension AppController {
    /// Entry point for NSWorkspace app activations (the activated app may be nil).
    internal func handleManualResizeActivationCandidate(pid: pid_t?) {
        // No frontmost application: like ActiveFit, leave detached windows as they are.
        guard let pid else {
            return
        }
        handleManualResizeFocusChange(pid: pid)
    }

    /// Decides what happens to manually-resized (detached) windows when focus moves. This mirrors
    /// ActiveFit's reveal-exit policy so the two features stay consistent: a managed layout window
    /// becoming active returns the other detached windows on its display to their zone frame, while
    /// focus on Zonogy itself or on an unmanaged/untracked window leaves detached windows at their
    /// custom size. Displays are independent, so focus changes on one display never disturb detached
    /// windows on another.
    internal func handleManualResizeFocusChange(pid: pid_t) {
        guard !manualResizeDetachedWindowIds.isEmpty || stickyResizeEnabled else {
            return
        }

        guard pid != getpid(),
              let focused = windowController.focusedWindowIfTracked(pid: pid),
              isLayoutManagedWindow(focused),
              let screenId = focused.screenDisplayId ?? detectScreenId(for: focused) else {
            return
        }

        // A managed layout window became active: snap the other detached windows on its display
        // back to their zone frame, keeping the now-active window at its custom size.
        let candidateIds = manualResizeDetachedWindowIds.filter { windowId in
            windowId != focused.windowId && windowController.window(withId: windowId)?.screenDisplayId == screenId
        }
        Logger.debug("Manual resize focus change for pid \(pid) (focused: \(focused.windowId), candidates on its display: \(candidateIds.count))")
        for windowId in candidateIds {
            snapManuallyResizedWindowBackToZoneIfNeeded(windowId: windowId, reason: "focus-change")
        }

        // Sticky Resize: restore the now-active window's remembered manual size.
        guard stickyResizeEnabled,
              let zoneIndex = focused.zoneIndex else {
            return
        }

        _ = restoreStickyResizeFrameIfNeeded(
            for: focused,
            screenId: screenId,
            zoneIndex: zoneIndex,
            reason: "focus-change"
        )
    }

    internal func snapManuallyResizedWindowBackToZoneIfNeeded(windowId: Int, reason: String) {
        guard manualResizeDetachedWindowIds.contains(windowId) else {
            return
        }

        // ActiveFit owns a window's frame while it is revealed, so — like the Sticky Resize restore
        // and zone sync paths — leave revealed windows alone here instead of snapping them to the
        // zone frame. Moving one would desync its actual position from ActiveFit's cached reveal
        // state (the window would sit at rest while resize-bar avoidance and frame-retry suppression
        // still key off the reveal frame). ActiveFit returns it to rest when focus next moves to
        // another managed window on its display (it deliberately keeps reveal on focus to an
        // unmanaged window).
        if activeFitStates[windowId] != nil {
            return
        }

        defer { manualResizeDetachedWindowIds.remove(windowId) }

        guard let managed = windowController.window(withId: windowId),
              let zoneIndex = managed.zoneIndex else {
            return
        }

        let screenId = managed.screenDisplayId ?? detectScreenId(for: managed)
        guard let screenId,
              let context = screenContexts[screenId],
              let descriptor = descriptor(for: screenId),
              let zone = context.zoneController.zone(at: zoneIndex) else {
            return
        }

        let targetFrame = frameWithMargin(for: zone, in: context.zoneController)
        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug("Manual resize snapback: restoring window \(windowId) to zone \(zone.index) on screen \(screenIndex) (reason: \(reason))")
        windowController.moveWindow(managed, to: targetFrame, on: descriptor)
    }
}

// MARK: - DragDropCoordinatorDelegate (floating re-entry)

extension AppController {
    func resumeFloatingDrag(windowId: Int, frame: CGRect, originScreenId: CGDirectDisplayID?) {
        guard let managed = windowController.window(withId: windowId) else {
            return
        }
        let screenId = originScreenId ?? detectScreenId(for: managed) ?? activeScreenId()
        assignWindowToFloatingZone(
            managed,
            on: screenId,
            placement: .currentFrame,
            reason: "control-command-release"
        )
        floatingDragHandler.beginDrag(windowId: windowId, originScreenId: screenId)
        floatingDragHandler.updateDrag(frame: frame)
    }

    private func captureFloatingScreenFrame(for window: ManagedWindow, on screenId: CGDirectDisplayID) -> CGRect? {
        guard let descriptor = descriptor(for: screenId) else {
            return nil
        }
        let actualFrame = window.actualFrame
        // actualFrame is already in accessibility coordinates for external windows
        return descriptor.accessibilityToScreen(actualFrame)
    }

    private func restoreFloatingOccupant(from context: TiledToFloatingDragContext) {
        guard let displacedId = context.displacedWindowId,
              let displaced = windowController.window(withId: displacedId) else {
            return
        }
        // Restore only an occupant that is still ours to restore: if it was independently
        // re-placed meanwhile (e.g. its app unminimized it and it landed in a zone), or the
        // floating slot has since gained a new occupant, leave things as they are.
        guard displaced.zoneIndex == nil,
              !displaced.isInFloatingZone,
              floatingZoneOccupant(on: context.floatingScreenId) == nil else {
            return
        }
        // The revert re-books the occupant itself below; suppress the deminiaturize
        // notification so the unminimize pipeline doesn't re-place (and re-target) it as a
        // newly arrived window. Armed unconditionally: the AX state may already read
        // unminimized while the notification is still in flight, and the suppression is
        // count-limited and time-bounded, so it cannot linger if no event ever arrives.
        suppressNextEvents(for: [displacedId], events: [.deminiaturized], reason: "floating-drag-revert")
        unminimizeWithPrePositioning(displaced, reason: "floating-drag-revert")
        // Restored passively at its pre-drag frame: focus stays with the window being dragged
        // (or just dropped).
        assignWindowToFloatingZone(
            displaced,
            on: context.floatingScreenId,
            placement: context.displacedWindowFrame.map { .frame($0) } ?? .currentFrame,
            activate: false,
            reason: "floating-drag-revert"
        )
    }

    /// Returns the origin zone the window was rebooked into, or nil when the origin was
    /// occupied or gone and the window was left unzoned.
    @discardableResult
    private func reinstateWindowFromFloatingContext(
        windowId: Int,
        context: TiledToFloatingDragContext,
        managed: ManagedWindow,
        reason: String
    ) -> ZoneKey? {
        clearFloatingZone(for: windowId, reason: reason)
        restoreFloatingOccupant(from: context)

        // Only rebook the origin zone if it is still empty — something else may have filled it
        // mid-conversion (e.g. a new window arriving in a still-targeted origin). Overwriting
        // would strand that occupant's assignment; leaving the window unzoned lets the caller
        // route it through the ongoing drag or the normal placement pipeline.
        if let originKey = context.originZoneKey,
           let originContext = screenContexts[originKey.screenId],
           let originZone = originContext.zoneController.zone(at: originKey.index),
           originZone.isEmpty {
            originContext.zoneController.assignWindow(windowId: windowId, toZoneIndex: originKey.index)
            setManagedWindow(managed, screenId: originKey.screenId, zoneIndex: originKey.index)
            // The conversion's sync recorded this zone as empty; without this, its next
            // genuine emptying would not register as newly empty for promotion.
            noteZoneReoccupiedOutsideSync(originKey)
            return originKey
        }
        if let screenId = context.originZoneKey?.screenId ?? context.originScreenId {
            setManagedWindow(managed, screenId: screenId, zoneIndex: nil)
        }
        return nil
    }

    internal func cancelTiledFloatingConversionIfNeeded(windowId: Int, reason: String) {
        guard let context = tiledToFloatingDragContexts.removeValue(forKey: windowId),
              let managed = windowController.window(withId: windowId) else {
            return
        }
        let restoredOriginKey = reinstateWindowFromFloatingContext(
            windowId: windowId,
            context: context,
            managed: managed,
            reason: reason
        )
        if restoredOriginKey == nil {
            // The origin was taken mid-conversion; route the window through normal placement
            // instead of leaving it unzoned.
            windowPlacementManager.placeNewWindow(managed)
        } else {
            syncWindowsToZones()
        }
    }
}
