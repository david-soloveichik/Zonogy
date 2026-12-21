import Foundation
import AppKit
import ApplicationServices

/// Handles hotkeys, system events, and display reconfiguration.
extension AppController {
    internal func currentWindowCounts() -> (managed: Int, placeholders: Int) {
        (windowController.allWindows.count, placeholderCoordinator.activePlaceholderCount)
    }

    func hotkeyService(_ service: HotkeyService, didTrigger action: HotkeyService.Action) {
        // While the WinShot chooser is open, other shortcuts dismiss it instead of running. Exceptions:
        // showWinShotChooser cycles to the next snapshot (handled in showWinShotChooser()), and the
        // time-travel debug capture runs as at any other time and leaves the chooser open (it changes
        // nothing, and it may well be capturing the chooser's own misbehavior).
        if winShotChooserController.isActive, action != .showWinShotChooser, action != .captureTimeTravelLogs {
            Logger.debug("Hotkey \(action) dismissed WinShot chooser")
            winShotChooserController.hide()
            return
        }

        switch action {
        case .addZone:
            Logger.debug("Hotkey add zone triggered")
        case .removeZone:
            Logger.debug("Hotkey remove zone triggered")
        case .collapseToOneZone:
            Logger.debug("Hotkey collapse to one zone triggered")
        case .captureTimeTravelLogs:
            Logger.debug("Hotkey capture time-travel logs triggered")
        case .clearOrResetZones:
            Logger.debug("Hotkey clear or reset zones triggered")
        case .clearOrResetZonesAtCursor:
            Logger.debug("Hotkey clear or reset zones at cursor triggered")
        case .minimizeActiveWindow:
            Logger.debug("Hotkey minimize active window triggered")
        case .minimizeWindowOrRemoveZoneAtCursor:
            Logger.debug("Hotkey minimize window or remove zone at cursor triggered")
        case .saveWinShotSnapshot:
            Logger.debug("Hotkey save WinShot snapshot triggered")
        case .showWinShotChooser:
            Logger.debug("Hotkey show WinShot chooser triggered")
        case .showLauncher:
            Logger.debug("Hotkey show launcher triggered")
        case .toggleTargetZoneWithFocusedWindow:
            Logger.debug("Hotkey toggle target zone w/ focused window triggered")
        case .moveFocusedWindowToTargetZone:
            Logger.debug("Hotkey move focused window to target zone triggered")
        }
        triggerShortcut(action)
    }

    func hotkeyService(_ service: HotkeyService, didRelease action: HotkeyService.Action) {
        // Deferred through the same channel as triggerShortcut, so a quick tap's release is handled
        // after the press block that armed the hold follow-up, never before it.
        MainRunLoop.perform { [weak self] in
            self?.handleShortcutHoldRelease(action)
        }
    }

    // MARK: - SystemEventMonitorDelegate

    func systemEventMonitor(_ monitor: SystemEventMonitor, handleKeyEvent event: NSEvent) -> Bool {
        hotkeyService.handleLocalShortcut(event: event)
    }

    func systemEventMonitor(_ monitor: SystemEventMonitor, observeChordBreak event: NSEvent) {
        hotkeyService.handleLocalChordBreak(event: event)
    }

    func systemEventMonitor(_ monitor: SystemEventMonitor, didActivate application: NSRunningApplication?) {
        lastApplicationActivation = application.map { ($0.processIdentifier, ProcessInfo.processInfo.systemUptime) }
        let appDescription = application.map { "\($0.localizedName ?? "Unknown"), pid \($0.processIdentifier), bundle \($0.bundleIdentifier ?? "nil")" } ?? "nil"
        Logger.debug("NSWorkspace notification received: didActivateApplication (\(appDescription))")

        if isLoginWindowApplication(application) {
            handleLoginWindowDidActivate(reason: "workspace-activation")
            return
        }
        if enterLoginWindowProtectionIfFrontmost(reason: "application-activation") {
            return
        }
        if loginWindowIsActive {
            // macOS can deliver the returning app's activation before loginwindow's
            // deactivation notification. Start the same readiness-gated recovery either way.
            handleLoginWindowDidDeactivate(reason: "regular-application-activated")
        }
        if shouldIgnoreDueToSleepWake(event: "NSWorkspace.didActivateApplicationNotification") {
            return
        }
        handleApplicationActivated(application)
    }

    /// Everything an application's activation updates: the previous application's windows are
    /// validated, the activated one is captured, and focus-driven state (manual-resize snapback,
    /// ActiveFit, the floating zone, the frontmost managed window, recency) follows it. Also run
    /// for the frontmost application after wake, whose activation arrived during protection.
    internal func handleApplicationActivated(_ application: NSRunningApplication?) {
        if let previousPid = lastActiveApplicationPid {
            _ = validationRetryManager.validateWindowsForApplication(pid: previousPid, trigger: .workspaceActivationPreviousApp)
        }
        if let application {
            lastActiveApplicationPid = application.processIdentifier
        }
        handleApplicationEvent(application)

        // Sync the frontmost managed window and refresh resize handles on app activation.
        // AXFocusedWindowChanged notifications only fire when focus changes *within* an app,
        // not when the app itself is activated, so we can't rely on windowFocusChanged here.
        let focusedManagedWindow: ManagedWindow? = {
            guard let pid = application?.processIdentifier else {
                return nil
            }
            return windowController.focusedWindowIfTracked(pid: pid)
        }()
        // A late activation report can arrive once one of the application's untracked windows is
        // being dragged; its frame reasserts wait then, as on a focus change (see windowFocusChanged).
        if !isUntrackedWindowDragActive(pid: application?.processIdentifier) {
            handleManualResizeActivationCandidate(pid: application?.processIdentifier)
            handleActiveFitActivationCandidate(pid: application?.processIdentifier)
        }
        handleFloatingZoneActivationChange(focusedPid: application?.processIdentifier, reason: "workspace-activate")
        runFocusedWindowCheck()

        if focusedManagedWindow != nil {
            exitPinnedResizeBarMode(reason: "managed-window-activation")
        }

        // App activation raises the app's focused window without an in-app focus change, so the
        // windowFocusChanged rescue never sees it; rescue a parked window from here as well.
        if let focusedManagedWindow, !isActivityRecordingSuppressed() {
            rescueWindowRaisedFromBehindFullScreen(focusedManagedWindow)
        }
        setCurrentFrontmostManagedWindowId(focusedManagedWindow?.windowId, reason: "workspace-activate")
        refreshResizeHandles()

        // Record window activity for CmdTab recency tracking.
        // Skip during activity suppression to avoid twitchy recordings during floating zone/WinShot operations.
        if let applicationPid = application?.processIdentifier,
           let focusedManagedWindow,
           !isActivityRecordingSuppressed() {
            recordActiveWindowForHistoryDebounced(windowId: focusedManagedWindow.windowId, pid: applicationPid, reason: "workspace-activate")
        }

        // Record app activation for Launcher app recency ordering.
        // This is the single source of truth for app recency - triggered by NSWorkspace
        // didActivateApplicationNotification which fires for all app activations (Dock clicks,
        // Cmd-Tab, window clicks, Launcher, etc.) regardless of whether the app has windows.
        if let bundleId = application?.bundleIdentifier {
            LaunchItemUsageStore.shared.recordAppActivation(bundleIdentifier: bundleId)
        }
    }

    func systemEventMonitor(_ monitor: SystemEventMonitor, didLaunch application: NSRunningApplication?) {
        let appDescription = application.map { "\($0.localizedName ?? "Unknown"), pid \($0.processIdentifier), bundle \($0.bundleIdentifier ?? "nil")" } ?? "nil"
        Logger.debug("NSWorkspace notification received: didLaunchApplication (\(appDescription))")
        if shouldIgnoreDueToSleepWake(event: "NSWorkspace.didLaunchApplicationNotification") {
            return
        }

        // A Finder relaunch rebuilds the desktop hierarchy (the cached snapshot carried the
        // icon holes across the restart). Run the desktop-change notification path — its
        // debounce plus follow-up waits out the hierarchy rebuild before recomputing.
        if application?.bundleIdentifier == "com.apple.finder" {
            desktopChangeWatchService.notifyDesktopChanged()
        }

        // Dismiss Launcher only when a manageable application launches
        if launcherController.isActive,
           let application,
           shouldManage(application: application) {
            launcherController.hide()
            Logger.debug("Launcher: Hidden because managed application launched")
        }

        handleApplicationEvent(application)
    }

    func systemEventMonitor(_ monitor: SystemEventMonitor, didUnhide application: NSRunningApplication?) {
        if shouldIgnoreDueToSleepWake(event: "NSWorkspace.didUnhideApplicationNotification") {
            return
        }
        handleApplicationEvent(application)
    }

    func systemEventMonitor(_ monitor: SystemEventMonitor, didDeactivate application: NSRunningApplication?) {
        if isLoginWindowApplication(application) {
            handleLoginWindowDidDeactivate(reason: "workspace-deactivation")
            return
        }
        if enterLoginWindowProtectionIfFrontmost(reason: "application-deactivation") {
            return
        }
        if shouldIgnoreDueToSleepWake(event: "NSWorkspace.didDeactivateApplicationNotification") {
            return
        }
        handleApplicationStateChange(application)
    }

    func systemEventMonitor(_ monitor: SystemEventMonitor, didHide application: NSRunningApplication?) {
        if enterLoginWindowProtectionIfFrontmost(reason: "application-hide")
            || shouldIgnoreDueToSleepWake(event: "NSWorkspace.didHideApplicationNotification") {
            // Handled after wake if the application is still hidden then.
            if let application {
                applicationsHiddenDuringProtection.insert(application.processIdentifier)
            }
            return
        }
        guard let application else { return }
        handleApplicationHidden(application)
    }

    /// Zonogy converts hiding a managed application into minimizing its windows, and does not leave
    /// the application hidden: it minimizes the windows while the application is hidden (unhiding it
    /// first would show them for a moment), then unhides it (`unhideOnceMinimized`). Also run for an
    /// application found hidden: after wake, at startup, and when one of its windows is captured.
    internal func handleApplicationHidden(_ application: NSRunningApplication) {
        let pid = application.processIdentifier
        let windows = windowController.allWindows.filter { $0.backing.pid == pid }
        // An application without managed windows keeps its hide.
        guard !windows.isEmpty else {
            handleApplicationStateChange(application)
            return
        }

        // Every unminimized window not already being minimized: placed ones, and ones not yet placed
        // (at startup, say).
        let windowsToMinimize = windows.filter { window in
            pendingMinimizeVerifications[window.windowId] == nil
                && (window.isPlacedInZone || !window.isMinimizedPerAccessibility)
        }
        let emptiesZones = windowsToMinimize.contains { $0.isPlacedInZone }
        if !windowsToMinimize.isEmpty {
            Logger.debug(
                "Minimizing \(windowsToMinimize.count) window(s) of hidden application \(application.localizedName ?? "Unknown") (pid \(pid))"
            )
        }
        for window in windowsToMinimize {
            // Hiding an app is a user dismissal of its windows: give them the same
            // CmdTab just-minimized skip as a direct minimize (the programmatic
            // minimize below suppresses the notification that would otherwise mark).
            recentUserMinimizeTracker.recordUserMinimize(windowId: window.windowId)
            performProgrammaticMinimizeCleanup(window, reason: "hide-to-minimize", retarget: true)
            scheduleMinimizeVerification(windowId: window.windowId, reason: "hide-to-minimize")
        }
        if emptiesZones {
            syncWindowsToZones()
        }

        // At once when nothing needed minimizing.
        unhideOnceMinimized(pid: pid)
        // Destroyed-window validation, as after a deactivation.
        handleApplicationStateChange(application)
    }

    /// The last step of `handleApplicationHidden`: unhides a hidden application once none of its
    /// windows has a minimize check pending. Unhiding before the minimizes take effect would bring
    /// the windows back. A managed application left hidden would trouble the rest of Zonogy: raising
    /// any one of its windows, for one, brings back all of them.
    internal func unhideOnceMinimized(pid: pid_t) {
        guard let application = NSRunningApplication(processIdentifier: pid), application.isHidden,
              // An application left without managed windows keeps its hide, as in `handleApplicationHidden`.
              windowController.allWindows.contains(where: { $0.backing.pid == pid }) else {
            return
        }
        let hasPendingCheck = pendingMinimizeVerifications.keys.contains {
            windowController.window(withId: $0)?.backing.pid == pid
        }
        guard !hasPendingCheck else { return }
        Logger.debug("Unhiding \(application.localizedName ?? "Unknown") (pid \(pid)): no minimize of its windows is pending")
        application.unhide()
    }

    func systemEventMonitor(_ monitor: SystemEventMonitor, didTerminate application: TerminatedApplication) {
        // Needs no Accessibility, so a quit ends its launch even while sleep/wake protection is active.
        endLaunchWait(application.bundleIdentifier)
        if shouldIgnoreDueToSleepWake(event: "application termination (pid \(application.pid))") {
            // Handled after wake.
            applicationsTerminatedDuringProtection.append(application)
            return
        }
        handleApplicationTermination(application)
    }

    func systemEventMonitorActiveSpaceDidChange(_ monitor: SystemEventMonitor) {
        Logger.debug("NSWorkspace notification received: activeSpaceDidChange")
        if shouldIgnoreDueToSleepWake(event: "NSWorkspace.activeSpaceDidChangeNotification") {
            return
        }
        scheduleFullScreenRescanForSpaceChange()
        attemptPendingWinShotOpensAfterFullScreenExit(reason: "space-change")
    }

    func systemEventMonitorScreensDidSleep(_ monitor: SystemEventMonitor) {
        Logger.debug("SystemEventMonitor: NSWorkspace.screensDidSleepNotification received")
        handleScreensDidSleep()
    }

    func systemEventMonitorScreensDidWake(_ monitor: SystemEventMonitor) {
        Logger.debug("SystemEventMonitor: NSWorkspace.screensDidWakeNotification received")
        handleScreensDidWake()
    }

    func systemEventMonitorScreensDidChange(_ monitor: SystemEventMonitor) {
        if shouldIgnoreDueToSleepWake(event: "NSApplication.didChangeScreenParametersNotification") {
            return
        }
        Logger.debug("Screen configuration change notification received from AppKit")
        scheduleScreenTopologyRefresh(reason: "appkit-notification")
    }

    /// The focused-window check (see "Window Capture" in SPECIFICATION-IMPLEMENTATION.md): classifies
    /// the frontmost application's focused window and acts on the result. A confirmed-unmanaged
    /// window's screen, or a focused sheet's, goes into `unmanagedFocusedWindowScreenId`, which
    /// hides resize bars there (`refreshResizeHandles()` runs when it changes); an implicit floating
    /// target follows a placed or unmanaged window's display; the focused window repairs stale
    /// full-screen pause state; and an untracked window that passes every management rule gets its
    /// application captured. An unresolved result is retried.
    internal func runFocusedWindowCheck() {
        let previousScreenId = unmanagedFocusedWindowScreenId
        let resolution = classifyFocusedWindow()
        let newScreenId: CGDirectDisplayID?
        // A placed managed window or an unmanaged one says where the user is working; the other
        // resolutions (Zonogy's own windows, windows still on their way into a zone) say nothing.
        var frontmost: (pid: pid_t, screenId: CGDirectDisplayID)?

        switch resolution {
        case .managed(let window, let pid, let focusedElement, let sheetFocused):
            cancelFocusedWindowCheckRetry()
            let focusedScreenId = window.screenDisplayId ?? detectScreenId(for: window)
            if let focusedScreenId {
                frontmost = (pid, focusedScreenId)
                repairFullScreenPauseStateFromFocusedWindowIfNeeded(
                    focusedWindow: focusedElement,
                    pid: pid,
                    screenId: focusedScreenId,
                    reason: "managed-focus"
                )
            }
            // A sheet is itself a window Zonogy does not manage, and it can stick out past its
            // window over the resize bars, so its focus hides them like any unmanaged focus.
            newScreenId = sheetFocused ? focusedScreenId : nil
        case .managedUnknown:
            cancelFocusedWindowCheckRetry()
            newScreenId = nil
        case .unmanaged(let screenId, let pid, let focusedElement, let reason):
            cancelFocusedWindowCheckRetry()
            frontmost = (pid, screenId)
            repairFullScreenPauseStateFromFocusedWindowIfNeeded(
                focusedWindow: focusedElement,
                pid: pid,
                screenId: screenId,
                reason: "unmanaged-focus-\(reason)"
            )
            newScreenId = screenId
        case .unresolved(let pid, let focusedElement, let reason):
            if reason == "window-appears-manageable", let focusedElement {
                if let focusedScreenId = detectScreenId(for: focusedElement) {
                    repairFullScreenPauseStateFromFocusedWindowIfNeeded(
                        focusedWindow: focusedElement,
                        pid: pid,
                        screenId: focusedScreenId,
                        reason: "unresolved-focus-\(reason)"
                    )
                }
                // A manageable window that earlier captures missed (see "Window Capture" in
                // SPECIFICATION-IMPLEMENTATION.md): capture its application now.
                if windowController.managedWindow(matching: focusedElement) == nil,
                   let application = NSRunningApplication(processIdentifier: pid) {
                    Logger.debug("Focused window of pid \(pid) appears manageable but is untracked; capturing its application")
                    scheduleCapture(for: application, delay: 0.0)
                }
            }
            scheduleFocusedWindowCheckRetry(for: pid, reason: reason)
            newScreenId = nil
        }

        unmanagedFocusedWindowScreenId = newScreenId
        // Not while CmdTab is open: its tentative target must stay restorable, and the chooser
        // must not jump displays under the user. The next focus change after CmdTab closes moves
        // the target.
        if let frontmost, !cmdTabController.isActive {
            // A follow counts from its application's activation, since resolving the newly
            // frontmost window can take a while (a slow application, a retried check). A focus
            // change can also arrive before the activation; that follow counts from now.
            let activation = lastApplicationActivation
            let activationTime = activation?.pid == frontmost.pid ? activation?.time : nil
            targetedZoneManager.followFrontmostWindow(
                of: frontmost.pid,
                onDisplay: frontmost.screenId,
                pointerScreenId: resolveCursorScreenId(),
                reason: "frontmost-window",
                startedAt: activationTime ?? ProcessInfo.processInfo.systemUptime
            )
        }

        // Focus/activation changes reorder windows relative to placeholders (e.g. a clicked
        // window rises above one): recompute placeholder pass-through regions.
        schedulePlaceholderPassThroughRefresh(reason: "focus-update")

        if previousScreenId != newScreenId {
            refreshResizeHandles()
        }
    }

    internal func cancelFocusedWindowCheckRetry() {
        focusedWindowCheckRetryState?.workItem?.cancel()
        focusedWindowCheckRetryState = nil
    }

    private func scheduleFocusedWindowCheckRetry(for pid: pid_t, reason: String) {
        guard !sleepWakeProtectionActive else {
            cancelFocusedWindowCheckRetry()
            return
        }

        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            cancelFocusedWindowCheckRetry()
            return
        }

        if focusedWindowCheckRetryState?.pid != pid {
            cancelFocusedWindowCheckRetry()
            focusedWindowCheckRetryState = FocusedWindowCheckRetryState(pid: pid, attempt: 0, workItem: nil)
        }

        guard var retry = focusedWindowCheckRetryState else {
            return
        }

        if let workItem = retry.workItem, !workItem.isCancelled {
            return
        }

        guard retry.attempt < focusedWindowCheckRetryDelays.count else {
            Logger.keep("Focused-window check retries exhausted for pid \(pid) after \(retry.attempt) attempts (reason: \(reason))")
            focusedWindowCheckRetryState = nil
            return
        }

        let delay = focusedWindowCheckRetryDelays[retry.attempt]
        let nextAttempt = retry.attempt + 1
        Logger.debug(
            "Scheduling focused-window check retry #\(nextAttempt) for pid \(pid) in \(String(format: "%.1f", delay))s (reason: \(reason))"
        )

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard !self.sleepWakeProtectionActive else {
                self.cancelFocusedWindowCheckRetry()
                return
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                self.cancelFocusedWindowCheckRetry()
                return
            }

            self.focusedWindowCheckRetryState?.workItem = nil
            self.focusedWindowCheckRetryState?.attempt = nextAttempt
            Logger.debug("Running focused-window check retry #\(nextAttempt) for pid \(pid)")
            self.runFocusedWindowCheck()
        }

        retry.workItem = workItem
        focusedWindowCheckRetryState = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    // MARK: - DisplayReconfigurationMonitorDelegate

    func displayMonitor(_ monitor: DisplayReconfigurationMonitor, didObserve event: DisplayReconfigurationMonitor.Event) {
        if shouldIgnoreDueToSleepWake(event: "CGDisplayReconfigurationCallback") {
            return
        }
        var components: [String] = []
        if event.isAdd { components.append("add") }
        if event.isRemove { components.append("remove") }
        if event.isMove { components.append("move") }
        if event.isEnabled { components.append("enabled") }
        if event.isDisabled { components.append("disabled") }
        if event.isConfigurationChange { components.append("config-change") }
        let description = components.isEmpty ? "unknown" : components.joined(separator: ",")
        Logger.debug("CGDisplay callback for id \(event.displayId) flags: \(description)")
        scheduleScreenTopologyRefresh(reason: "cgdisplay-\(description)", affectedDisplayIds: Set([event.displayId]))
    }

    private func suppressManualMoveHandling(for interval: TimeInterval, reason: String) {
        let newDeadline = Date().addingTimeInterval(interval)
        if manualMoveSuppressionDeadline == nil || newDeadline > manualMoveSuppressionDeadline! {
            manualMoveSuppressionDeadline = newDeadline
        }

        if dragDropCoordinator.isDragging {
            Logger.debug("Ending in-flight drag session due to manual move suppression (\(reason))")
            dragDropCoordinator.tearDownDragSession()
            syncWindowsToZones()
        }

        Logger.debug("Manual move handling suppressed for \(String(format: "%.2f", interval))s (reason: \(reason))")
    }

    internal func shouldSuppressManualMoveHandling(windowId: Int, event: String) -> Bool {
        guard let deadline = manualMoveSuppressionDeadline else {
            return false
        }
        if Date() < deadline {
            Logger.debug("Suppressed manual \(event) for window \(windowId) while displays stabilize")
            return true
        }
        manualMoveSuppressionDeadline = nil
        return false
    }

    internal func scheduleScreenTopologyRefresh(
        reason: String,
        affectedDisplayIds: Set<CGDirectDisplayID> = [],
        includesWake: Bool = false
    ) {
        // A display change invalidates the zone-navigation snapshot; drop any in-flight gesture.
        // Likewise drop any pending shortcut-hold follow-up now, at schedule time: the debounced
        // refresh below can run after the follow-up would fire on stale pre-refresh state.
        zoneNavigationInterceptor.resetEngagement()
        cancelZoneNavigation(reason: "screen-topology-refresh")
        cancelShortcutHoldFollowUp(reason: "screen-topology-refresh-scheduled")
        suppressManualMoveHandling(for: manualMoveSuppressionDuration, reason: reason)
        if let existingReason = pendingScreenChangeReason {
            pendingScreenChangeReason = "\(existingReason),\(reason)"
        } else {
            pendingScreenChangeReason = reason
        }
        pendingScreenChangeIncludesWake = pendingScreenChangeIncludesWake || includesWake

        pendingScreenChangeDisplayIds.formUnion(affectedDisplayIds)

        pendingScreenChangeWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingScreenChangeWorkItem = nil
            let hintedIds = self.pendingScreenChangeDisplayIds
            let resolvedReason = self.pendingScreenChangeReason ?? reason
            let refreshIncludesWake = self.pendingScreenChangeIncludesWake
            self.pendingScreenChangeDisplayIds.removeAll()
            self.pendingScreenChangeReason = nil
            self.pendingScreenChangeIncludesWake = false
            self.performScreenTopologyRefresh(
                reason: resolvedReason,
                hintedDisplayIds: hintedIds,
                includesWake: refreshIncludesWake
            )
        }
        pendingScreenChangeWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + screenChangeDebounceInterval, execute: workItem)
    }

    private func performScreenTopologyRefresh(
        reason: String,
        hintedDisplayIds: Set<CGDirectDisplayID>,
        includesWake: Bool
    ) {
        Logger.debug("Performing screen topology refresh due to \(reason) (hinted display ids: \(hintedDisplayIds.count))")
        // The schedule-time cancel can be outrun by a held arrow re-engaging during the debounce;
        // cancel again at the rebuild itself so no gesture snapshot survives it.
        cancelZoneNavigationForTopologyChange(reason: "screen-topology-refresh")

        let screens = NSScreen.screens
        // The arrangement before this refresh: a removed display's snapshots go to the display that
        // neighbored it in that arrangement (the remaining displays may shift once it is gone).
        let framesBeforeRefresh = screenContexts.mapValues { $0.descriptor.cocoaBounds }
        let rebuildResult = screenContextStore.rebuild(with: screens)

        // The primary display may have changed size/identity; fan the refreshed value out to every
        // subsystem that caches it for Cocoa<->Accessibility conversion (see helper below).
        refreshCachedPrimaryScreenBounds()

        if rebuildResult.addedDisplayIds.isEmpty,
           rebuildResult.removedContexts.isEmpty,
           rebuildResult.visibleFrameChangedDisplayIds.isEmpty,
           !rebuildResult.orderChanged,
           !rebuildResult.arrangementChanged {
            Logger.debug("Screen topology unchanged after refresh request (\(reason))")
        } else {
            // Display changes reflow desktop icons: drop the cached icon frames so the
            // pass-through refreshes triggered by the syncs below read fresh geometry, and
            // run the desktop-change notification path to catch Finder's settled reflow.
            lastDesktopIconFramesReadTime = nil
            desktopChangeWatchService.notifyDesktopChanged()
        }

        if !rebuildResult.addedDisplayIds.isEmpty {
            Logger.debug("Detected new display ids: \(rebuildResult.addedDisplayIds)")
        }

        if !rebuildResult.removedContexts.isEmpty {
            let removedIds = rebuildResult.removedContexts.map { $0.displayId }
            Logger.debug("Detected removed display ids: \(removedIds)")
        }

        if rebuildResult.arrangementChanged {
            Logger.debug("Display arrangement changed")
        }

        if !rebuildResult.visibleFrameChangedDisplayIds.isEmpty {
            Logger.debug("Active screen area changed: \(rebuildResult.visibleFrameChangedDisplayIds)")
            for screenId in rebuildResult.visibleFrameChangedDisplayIds {
                clearRememberedManualResizeSizes(on: screenId, reason: "screen-visible-frame-changed")
            }
        }

        if !rebuildResult.removedContexts.isEmpty {
            handleRemovedScreens(rebuildResult.removedContexts, framesBeforeRemoval: framesBeforeRefresh)
        }

        for displayId in rebuildResult.addedDisplayIds {
            handleWinShotSnapshotsForAddedScreen(displayId)
            withTargetChangeFlashSuppressed {
                targetedZoneManager.targetAfterCreatingZone(on: displayId, reason: "screen-added")
            }
        }

        targetedZoneManager.ensureTargetedZone(reason: "screens-changed")

        syncWindowsToZones()
        activeFitRefreshAfterZoneTopologyChange(reason: "screens-changed")

        // Re-detect full-screen state from scratch, with pause changes held across the clear and the
        // scan: a display still in full screen must not pass through an exit, which would place the
        // windows waiting for a display.
        holdingFullScreenPauseChanges {
            fullScreenTracker.clearAllState()
            scanAllWindowsForFullScreenState()
        }
        enforceHiddenParkedSpaces(reason: "display-change-recapture")
        // The rebuilt screen model and re-scanned full-screen state decide which screens are
        // navigable; the cancel at the top published the pre-rebuild answer.
        syncEventTapGates()

        // Recapture after displays settle when meaningful changes occurred.
        // Always recapture after wake to catch windows that were deminiaturized or
        // created while events were suppressed during the sleep transition.
        if includesWake || !rebuildResult.addedDisplayIds.isEmpty || !rebuildResult.removedContexts.isEmpty || !rebuildResult.visibleFrameChangedDisplayIds.isEmpty || rebuildResult.orderChanged || rebuildResult.arrangementChanged {
            let recaptureReason = includesWake ? "wake" : "screen-change"
            scheduleWindowRecapture(delay: 0.5, reason: recaptureReason)
            scheduleWindowRecapture(delay: 1.5, reason: recaptureReason)

            // The Dock rebuilds its accessibility hierarchy on wake / display reconfiguration, which
            // can leave Zonogy's cached Dock AX observer bound to a stale element (hover silently
            // stops producing DockMenus). Re-establish it so hover detection rebinds to the new tree.
            // See SPECIFICATION-DOCKMENUS.md "Accessibility API Workarounds".
            dockMenusCoordinator?.reestablishDockObserver(reason: recaptureReason)
        }
    }

    /// Refresh every cached primary-display bounds copy from the screen-context store after a
    /// topology change. The store (refreshed in `ScreenContextStore.rebuild`) is the single source
    /// of truth; this fans the new value out to subsystems that keep their own cached copy for
    /// Cocoa<->Accessibility conversion. Centralized so there is exactly one place to update when a
    /// subsystem starts caching the primary bounds — the primary display's height is the shared
    /// flip reference for every screen, so a stale copy mis-positions windows on all displays.
    private func refreshCachedPrimaryScreenBounds() {
        primaryScreenId = screenContextStore.primaryDisplayId
        primaryScreenBounds = screenContextStore.primaryScreenBounds
        windowController.primaryScreenBounds = primaryScreenBounds
        dockMenusCoordinator?.updatePrimaryScreenBounds(primaryScreenBounds)
        fullScreenDebugOverlay?.updatePrimaryScreenBounds(primaryScreenBounds)
        notificationDebugOverlay?.updatePrimaryScreenBounds(primaryScreenBounds)
    }

}
