import Foundation
import AppKit
import ApplicationServices

/// Zone lifecycle: window commands, resize handle delegation, event suppression, and programmatic minimize.
extension AppController {

    // MARK: - Window Management

    func captureFrontmostWindow() {
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           let bundleId = frontmost.bundleIdentifier,
           configuration.applicationExceptionPolicy.ignoresApplication(forBundleIdentifier: bundleId) {
            Logger.debug("Frontmost application \(bundleId) is configured to be ignored.")
            return
        }

        guard let managed = windowController.captureFrontmostWindow() else {
            Logger.debug("No frontmost window available. Make sure Accessibility permissions are granted and another app has a visible window.")
            return
        }

        if let key = zoneKey(forManagedWindow: managed),
           let context = screenContexts[key.screenId],
           let zone = context.zoneController.zone(at: key.index),
           zone.occupantWindowId == managed.windowId {
            syncWindowsToZones()
            Logger.debug("Window \(managed.windowId) is already managed in zone \(key.index)")
            return
        }

        windowPlacementManager.placeNewWindow(managed)
        Logger.debug("Captured window \(managed.windowId)")
    }

    // MARK: - ZoneResizeHandleManagerDelegate

    internal func beginZoneResizeDrag(screenId: CGDirectDisplayID, separatorId: ZoneLayout.SeparatorIdentity) {
        Logger.debug("Zone resize drag began on \(screenContextStore.logDescription(for: screenId)) separator \(separatorId.logLabel)")
        zoneResizeDragScreenId = screenId
        liveResizePreviousFrames.removeAll()
        activeFitZoneResizeLoggedWindowIds.removeAll()
        // Return this display's revealed window to rest mode before live resizing, remembering it so
        // the drag end can re-evaluate it: the system-wide active window may be on another display.
        zoneResizeDragRevealedWindowId = revealedActiveFitStates(on: screenId).first?.windowId
        exitRevealMode(on: screenId, reason: "zone-resize-begin")
    }

    internal func endZoneResizeDrag(screenId: CGDirectDisplayID, separatorId: ZoneLayout.SeparatorIdentity) {
        Logger.debug("Zone resize drag ended on \(screenContextStore.logDescription(for: screenId)) separator \(separatorId.logLabel)")
        zoneResizeDragScreenId = nil
        liveResizePreviousFrames.removeAll()
        activeFitZoneResizeLoggedWindowIds.removeAll()

        // Refresh resize handles after the drag so overlap rules (ActiveFit and
        // frontmost-zone-1 suppression) take effect for the settled state.
        DispatchQueue.main.async { [weak self] in
            self?.refreshResizeHandles()
        }
    }

    func resizeHandleDragBegan(screenId: CGDirectDisplayID, separatorId: ZoneLayout.SeparatorIdentity) {
        beginZoneResizeDrag(screenId: screenId, separatorId: separatorId)
    }

    func resizeHandleDragged(screenId: CGDirectDisplayID, separatorId: ZoneLayout.SeparatorIdentity, delta: CGPoint) {
        guard let context = screenContexts[screenId] else { return }

        guard context.zoneController.separators().contains(where: { $0.id == separatorId }) else { return }

        let scalarDelta: CGFloat
        switch separatorId.orientation {
        case .vertical:
            scalarDelta = delta.x
        case .horizontal:
            scalarDelta = delta.y
        }

        guard abs(scalarDelta) > 0.001 else { return }

        clearRememberedManualResizeSizes(on: screenId, reason: "zone-resize-drag")

        // Apply resize
        context.zoneController.resizeBySeparator(id: separatorId, delta: scalarDelta)

        // Live separator drags only change zone geometry; use the fast sync path
        // and defer full reconciliation/indicator refresh until mouse-up.
        syncWindowsToZonesForLiveResize(screenId: screenId)
    }

    func isResizeHandleSyncBusy() -> Bool {
        windowController.isLiveResizeAXQueueBusy
    }

    func resizeHandleDragEnded(screenId: CGDirectDisplayID, separatorId: ZoneLayout.SeparatorIdentity) {
        endZoneResizeDrag(screenId: screenId, separatorId: separatorId)
        // Drain any in-flight async AX writes before the full sync, so stale
        // background writes cannot overwrite the corrected final frames.
        windowController.drainLiveResizeQueue()
        syncWindowsToZones()
        // With the final geometry applied, re-evaluate the window that was revealed on this display,
        // then the active window in case it now qualifies.
        if let windowId = zoneResizeDragRevealedWindowId {
            zoneResizeDragRevealedWindowId = nil
            activeFitReevaluateRestedWindow(windowId: windowId, reason: "zone-resize-end")
        }
        handleActiveFitActivationCandidate(pid: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        // Tiling windows may now occlude the floating-zone window after the resize.
        queueOcclusionBasedFloatingZoneMinimizationIfNeeded(on: screenId, reason: "zone-resize-end")
    }

    // MARK: - Event suppression helpers

    /// Suppress the next `count` occurrences of the given events for specific windows. Entries self-expire after `timeout`.
    internal func suppressNextEvents(
        for windowIds: [Int],
        events: Set<AppController.SuppressedEvent>,
        count: Int,
        timeout: TimeInterval = 3.0,
        reason: String
    ) {
        guard !windowIds.isEmpty, !events.isEmpty, count > 0 else { return }
        let deadline = Date().addingTimeInterval(timeout)
        for windowId in windowIds {
            var suppressions = eventSuppressions[windowId] ?? [:]
            for event in events {
                suppressions[event] = SuppressionEntry(remaining: count, deadline: deadline)
            }
            eventSuppressions[windowId] = suppressions
        }
        let eventList = events.map { $0.rawValue }.joined(separator: ",")
        Logger.debug(
            "Suppressing next \(count) event(s) [\(eventList)] for windows \(windowIds) until \(deadline) (reason: \(reason))"
        )
    }

    /// Convenience overload for suppressing the next single occurrence of a set of events.
    internal func suppressNextEvents(
        for windowIds: [Int],
        events: Set<AppController.SuppressedEvent>,
        timeout: TimeInterval = 3.0,
        reason: String
    ) {
        suppressNextEvents(for: windowIds, events: events, count: 1, timeout: timeout, reason: reason)
    }

    internal func isEventSuppressed(windowId: Int, event: AppController.SuppressedEvent) -> Bool {
        let now = Date()
        guard var suppressions = eventSuppressions[windowId],
              var entry = suppressions[event] else {
            return false
        }

        if entry.deadline < now || entry.remaining <= 0 {
            suppressions.removeValue(forKey: event)
            if suppressions.isEmpty {
                eventSuppressions.removeValue(forKey: windowId)
            } else {
                eventSuppressions[windowId] = suppressions
            }
            return false
        }

        entry.remaining -= 1
        suppressions[event] = entry.remaining > 0 ? entry : nil
        if suppressions[event] == nil {
            suppressions.removeValue(forKey: event)
        }
        if suppressions.isEmpty {
            eventSuppressions.removeValue(forKey: windowId)
        } else {
            eventSuppressions[windowId] = suppressions
        }

        Logger.debug("Suppressed event \(event.rawValue) for window \(windowId)")
        return true
    }

    /// Whether the next `event` for the window is still set to be suppressed, without consuming it.
    internal func hasPendingSuppression(windowId: Int, event: AppController.SuppressedEvent) -> Bool {
        guard let entry = eventSuppressions[windowId]?[event] else {
            return false
        }
        return entry.remaining > 0 && entry.deadline >= Date()
    }

    // MARK: - Programmatic actions

    internal func minimizeWindowProgrammatically(
        _ managed: ManagedWindow,
        reason: String,
        suppressTimeout: TimeInterval = 3.0
    ) {
        // Loop guard: when an external app is fighting our minimizes by re-unminimizing
        // them rapidly, route through the deferred queue so the app's queue can drain
        // first. This is a safety net for placement paths that requested `.synchronous`
        // displacement; `placeNewWindow` already uses `.deferred` directly.
        if minimizeLoopGuard.isLoopActive {
            Logger.debug(
                "Loop guard active: redirecting programmatic minimize to deferred queue for window \(managed.windowId) (reason: \(reason))"
            )
            queueDeferredMinimization(windowId: managed.windowId, reason: "loop-guard-\(reason)")
            return
        }

        suppressNextEvents(for: [managed.windowId], events: [.miniaturized], timeout: suppressTimeout, reason: reason)
        // Dropped here rather than by the suppressed notification (see `windowDidMiniaturize`).
        pendingExplicitUnminimizeFocusWindowIds.remove(managed.windowId)
        minimizeLoopGuard.recordProgrammaticMinimize(windowId: managed.windowId)
        windowController.minimizeWindow(managed)
    }

    internal func bulkProgrammaticMinimize(
        _ windows: [ManagedWindow],
        reason: String,
        assignmentCleanup: (ManagedWindow) -> Void
    ) {
        var uniqueWindows: [ManagedWindow] = []
        var seenWindowIds: Set<Int> = []
        for managed in windows where seenWindowIds.insert(managed.windowId).inserted {
            uniqueWindows.append(managed)
        }

        guard !uniqueWindows.isEmpty else {
            return
        }

        let windowIds = uniqueWindows.map(\.windowId)
        suppressNextEvents(for: windowIds, events: [.miniaturized], reason: reason)
        pendingExplicitUnminimizeFocusWindowIds.subtract(windowIds)

        for managed in uniqueWindows {
            windowController.minimizeWindow(managed)
        }

        for managed in uniqueWindows {
            assignmentCleanup(managed)
        }

        for managed in uniqueWindows {
            scheduleMinimizeVerification(windowId: managed.windowId, reason: reason)
        }
    }

    internal func performProgrammaticMinimizeCleanup(
        _ managed: ManagedWindow,
        reason: String,
        retarget: Bool = true
    ) {
        minimizeWindowProgrammatically(managed, reason: reason)
        removeWindowFromAllZones(windowId: managed.windowId, reason: reason, retarget: retarget)
    }

    internal func finalizeProgrammaticMinimize(windowId: Int, reason: String) {
        clearRevealModeForWindow(windowId: windowId, transitionToRest: false, reason: reason)
        activeFitClearSuppressionForWindow(windowId)
    }

    internal func scheduleMinimizeVerification(
        windowId: Int,
        reason: String,
        attempt: Int = 1,
        delay: TimeInterval? = nil
    ) {
        let delay = delay ?? (attempt == 1 ? 0.12 : 0.2)
        let pid = windowController.window(withId: windowId)?.backing.pid
        let verification = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.pendingMinimizeVerifications[windowId] = nil
            guard !self.sleepWakeProtectionActive else {
                Logger.debug("Minimize verification skipped for window \(windowId) because sleep/wake protection is active (reason: \(reason))")
                // An application hidden meanwhile still needs unhiding: wake handles it as hidden then.
                if let pid {
                    self.applicationsHiddenDuringProtection.insert(pid)
                }
                return
            }
            // Whatever this check concludes, a hidden application may now have no check pending
            // (one this check schedules counts).
            defer {
                if let pid {
                    self.unhideOnceMinimized(pid: pid)
                }
            }
            guard let managed = self.windowController.window(withId: windowId) else {
                Logger.debug("Minimize verification: window \(windowId) no longer tracked (reason: \(reason))")
                return
            }
            // Placed in a zone again since (restored, for one): nothing is left to verify, and a
            // retry or a second placement would undo the newer one.
            guard !managed.isPlacedInZone else {
                Logger.debug("Minimize verification: window \(windowId) was placed again; stopping (reason: \(reason))")
                return
            }

            let pidDescription = "pid \(managed.backing.pid), cgWindowId \(managed.backing.cgWindowId)"
            let isMinimized = managed.isMinimizedPerAccessibility
            Logger.debug(
                "Minimize verification attempt \(attempt) for window \(windowId) (\(pidDescription)), " +
                "isMinimized=\(isMinimized) (reason: \(reason))"
            )

            if isMinimized {
                Logger.debug("Minimize verification succeeded for window \(windowId) on attempt \(attempt)")
                self.finalizeProgrammaticMinimize(windowId: windowId, reason: reason)
                return
            }

            // An application not answering cannot say whether the window minimized (the minimize
            // still went to it; see `AXCall.setAttributeEvenIfUnavailable`), and a minimize the
            // loop guard deferred has not been sent yet: check again at the pace of the
            // availability check, without using up the attempt.
            if AXUnavailableApps.contains(managed.backing.pid) || self.deferredMinimizationCoordinator.isPending(windowId: windowId) {
                Logger.debug("Minimize verification for window \(windowId): its application is not answering, or its minimize is deferred; checking again (reason: \(reason))")
                self.scheduleMinimizeVerification(
                    windowId: windowId,
                    reason: reason,
                    attempt: attempt,
                    delay: AXUnavailableApps.checkIntervalSeconds
                )
                return
            }

            if attempt == 1 {
                Logger.debug("Minimize verification failed for window \(windowId); retrying (reason: \(reason))")
                self.minimizeWindowProgrammatically(managed, reason: reason)
                self.scheduleMinimizeVerification(windowId: windowId, reason: reason, attempt: 2)
                return
            }

            self.placeWindowThatDidNotMinimize(managed, reason: reason)
        }
        // A restore Zonogy requests cancels the check (`cancelPendingMinimization`): the window can
        // read unminimized before its placement, and a retry then would minimize it again.
        pendingMinimizeVerifications.updateValue(verification, forKey: windowId)?.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: verification)
    }

    /// A window still on screen after the retry is placed as if it had just been unminimized, so
    /// that, like any other window on screen, it occupies a zone.
    private func placeWindowThatDidNotMinimize(_ managed: ManagedWindow, reason: String) {
        guard !managed.isMinimizedPerAccessibility else {
            finalizeProgrammaticMinimize(windowId: managed.windowId, reason: reason)
            return
        }

        // Not minimized after all: drop any just-dismissed mark (an application hide sets one), so
        // CmdTab's initial selection does not skip the window.
        recentUserMinimizeTracker.clearMark(windowId: managed.windowId)
        // macOS controls a full-screen window's frame, so no zone can hold it.
        guard !isTrackedFullScreenWindow(managed) else {
            Logger.debug("Minimize verification: full-screen window \(managed.windowId) did not minimize; leaving it as it is (reason: \(reason))")
            return
        }
        Logger.debug("Minimize verification: window \(managed.windowId) did not minimize; placing it as if unminimized (reason: \(reason))")
        windowPlacementManager.placeNewWindow(managed)
    }

    // Protocol convenience overload (no duration parameter)
    internal func minimizeWindowProgrammatically(
        _ managed: ManagedWindow,
        reason: String
    ) {
        minimizeWindowProgrammatically(managed, reason: reason, suppressTimeout: 3.0)
    }

    /// Shared path for the user-initiated minimizes (the minimize shortcuts and the
    /// zone-navigation Minimize key): mark the window as just dismissed so CmdTab's initial
    /// selection skips it, optimistically retarget to the window's zone and show the Launcher
    /// (when enabled) so the user sees immediate feedback, then issue the AX minimize. Zone
    /// bookkeeping stays intact: the AXWindowMiniaturized notification handler
    /// (windowDidMiniaturize) runs the full pipeline.
    internal func userInitiatedMinimize(_ managed: ManagedWindow, optimisticReason: String) {
        recentUserMinimizeTracker.recordUserMinimize(windowId: managed.windowId)
        optimisticallyShowLauncherForMinimize(managed, reason: optimisticReason)
        windowController.minimizeWindow(managed)
    }

    /// Minimizes the currently active/key window using Cmd-M shortcut override.
    @discardableResult
    internal func minimizeActiveWindow() -> ShortcutHoldPolicy.PressOutcome {
        guard let (managed, pid) = managedWindowForFrontmostApplication(
            logPrefix: "minimizeActiveWindow"
        ) else {
            Logger.debug("minimizeActiveWindow: No eligible frontmost window to minimize")
            return .noAction
        }

        Logger.debug(
            "minimizeActiveWindow: Minimizing window \(managed.windowId) from pid \(pid)"
        )

        let vacatedZone = tiledVacatedZone(for: managed)
        userInitiatedMinimize(managed, optimisticReason: "cmd-m-optimistic")
        return .minimizedWindow(vacatedZone: vacatedZone)
    }

}
