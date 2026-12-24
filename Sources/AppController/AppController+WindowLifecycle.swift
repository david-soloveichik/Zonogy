/// Responds to window validation, removal, focus, minimize, and Accessibility events.
import Foundation
import AppKit
import ApplicationServices

extension AppController: WindowControllerDelegate, ValidationRetryManagerDelegate {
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

    func handleDestroyedWindows(_ windowIds: [Int], reason: String, retarget: Bool) {
        handleDestroyedWindows(windowIds, reason: reason, retarget: retarget, shouldSync: true)
    }

    func handleDestroyedWindows(
        _ windowIds: [Int],
        reason: String,
        retarget: Bool,
        shouldSync: Bool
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

        refreshOpenWinShotChooser()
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

    func windowWillClose(windowId: Int) {
        pendingExplicitUnminimizeFocusWindowIds.remove(windowId)
        if shouldIgnoreDueToSleepWake(event: "windowWillClose(\(windowId))") {
            return
        }
        Logger.debug("Window \(windowId) will close")

        handleDestroyedWindows([windowId], reason: "delegate-will-close", retarget: true)
    }

    func windowDidReplaceNativeTabBacking(windowId: Int, droppedWindowId: Int?) {
        // A dropped window's snapshots go, as a closed window's do: no window has its id any more.
        if let droppedWindowId {
            winShotManager.removeSnapshotsContaining(windowId: droppedWindowId)
            refreshOpenWinShotChooser()
        }
        // The tab now shown is a different window: it joins the tiling layer at once.
        reconcileTilingLayer()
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

        refreshOpenWinShotChooser()
        syncWindowsToZones()
        performWindowLayoutRemovalPostSyncCleanup(windowId: sourceWindowId, reason: "native-tab-source-collapse")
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

    // MARK: - Focus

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

    // MARK: - Minimize and restore

    func windowDidMiniaturize(windowId: Int) {
        if shouldIgnoreDueToSleepWake(event: "windowDidMiniaturize(\(windowId))") {
            pendingExplicitUnminimizeFocusWindowIds.remove(windowId)
            return
        }
        Logger.debug("Window \(windowId) did miniaturize")
        // This notification fires once the minimize animation completes and the window has
        // left the on-screen window list; a pass-through refresh that ran during the
        // animation punched a hole over the window that is now stale. Must precede the
        // suppression return below: programmatic minimizes suppress this event and skip
        // the sync whose refresh would otherwise heal the hole.
        schedulePlaceholderPassThroughRefresh(reason: "window-miniaturized")

        let isSuppressed = isEventSuppressed(windowId: windowId, event: .miniaturized)
        if !isSuppressed, let managed = windowController.window(withId: windowId),
           isOutdatedReport(of: managed, minimized: true) {
            return
        }
        clearOnScreenTracking(ofMinimizedWindow: windowId)

        if isSuppressed {
            // Zonogy's own minimize request already dropped any pending focus request. A restore
            // requested since (a quick Cmd-H then Cmd-Tab) has made a new one, which must survive.
            Logger.debug("Miniaturize notification suppressed for window \(windowId)")
            return
        }
        pendingExplicitUnminimizeFocusWindowIds.remove(windowId)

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

    /// Whether a report that `managed` was minimized (or unminimized) no longer holds. An application
    /// still animating earlier requests reports them late, after quick WinShot switches for one, when
    /// newer requests have already changed the window again. Acting on such a report would undo them.
    private func isOutdatedReport(of managed: ManagedWindow, minimized: Bool) -> Bool {
        guard let isMinimized = managed.minimizedStatePerAccessibility, isMinimized != minimized else {
            return false
        }
        Logger.debug("Ignoring an outdated report that window \(managed.windowId) was \(minimized ? "minimized" : "unminimized")")
        return true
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
        let managed = windowController.window(withId: windowId)
        if let managed, isOutdatedReport(of: managed, minimized: false) {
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
        guard let managed else {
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

    // MARK: - Accessibility notifications

    func windowController(
        _ controller: WindowController,
        shouldIgnoreAXNotification notification: String
    ) -> Bool {
        if !sleepWakeProtectionActive, notification == axDestroyedNotification {
            _ = enterLoginWindowProtectionIfFrontmost(reason: "AXUIElementDestroyed")
        }
        return shouldIgnoreDueToSleepWake(event: "AX notification \(notification)")
    }

    func windowAppDrivenMoveDidUpdate(windowId: Int, frame: CGRect) {
        if shouldIgnoreDueToSleepWake(event: "windowAppDrivenMoveDidUpdate(\(windowId))") {
            return
        }
        // Not while a display change is pending: macOS may be moving the window off a display that
        // is gone, and the screen model, still holding that display, would read the move as one
        // between displays. The display-change handling deals with such a window.
        if pendingScreenChangeWorkItem == nil {
            floatingZoneCoordinator.reconcileOccupantScreenAfterAppDrivenMove(
                windowId: windowId,
                accessibilityFrame: frame
            )
        }
        recaptureIfPlacedWindowMovedOffItsScreen(windowId: windowId, accessibilityFrame: frame)
        collapseToOneZoneIfWindowFillsDisplay(windowId: windowId)
        // The move may have changed the arrangement WinShot records (the floating window's frame).
        evaluateWinShotAutoSave()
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

    // MARK: - Window controller queries

    func screenDescriptor(for screenId: CGDirectDisplayID) -> ScreenDescriptor? {
        descriptor(for: screenId)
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
}
