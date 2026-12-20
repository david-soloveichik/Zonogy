import Foundation
import AppKit
import ApplicationServices
import OSLog

/// Sleep/wake pipeline: screens-off event gating, AX readiness polling, and post-wake recapture.
extension AppController {
    private static let loginWindowBundleIdentifier = "com.apple.loginwindow"

    // MARK: - Public entry points from SystemEventMonitor

    internal func handleScreensDidSleep() {
        let (managedWindowCount, placeholderCount) = currentWindowCounts()
        Logger.debug(
            "SleepWake: screensDidSleep received " +
            "(managed: \(managedWindowCount), placeholders: \(placeholderCount))"
        )
        enterSleepWakeProtection(reason: "screensDidSleep")
    }

    internal func handleLoginWindowDidActivate(reason: String) {
        let wasActive = loginWindowIsActive
        loginWindowIsActive = true

        guard !sleepWakeProtectionActive else {
            if !wasActive {
                Logger.debug("SleepWake: loginwindow became active while protection was already enabled (reason: \(reason))")
            }
            return
        }

        let (managedWindowCount, placeholderCount) = currentWindowCounts()
        Logger.debug(
            "SleepWake: loginwindow became active; entering protection " +
            "(reason: \(reason), managed: \(managedWindowCount), placeholders: \(placeholderCount))"
        )
        enterSleepWakeProtection(reason: "loginwindow-active")
    }

    internal func handleLoginWindowDidDeactivate(reason: String) {
        guard loginWindowIsActive else {
            return
        }

        loginWindowIsActive = false
        Logger.debug("SleepWake: loginwindow no longer active; starting wake readiness polling (reason: \(reason))")
        wakeLauncherFocusRequested = false
        if sleepWakeProtectionActive {
            startWakeReadinessPolling(reason: "loginwindow-inactive")
        }
    }

    @discardableResult
    internal func enterLoginWindowProtectionIfFrontmost(reason: String) -> Bool {
        guard isLoginWindowApplication(NSWorkspace.shared.frontmostApplication) else {
            return false
        }
        handleLoginWindowDidActivate(reason: reason)
        return true
    }

    internal func isLoginWindowApplication(_ application: NSRunningApplication?) -> Bool {
        application?.bundleIdentifier == Self.loginWindowBundleIdentifier
    }

    internal func handleScreensDidWake() {
        let (managedWindowCount, placeholderCount) = currentWindowCounts()
        Logger.debug(
            "SleepWake: screensDidWake received " +
            "(managed: \(managedWindowCount), placeholders: \(placeholderCount))"
        )
        wakeLauncherFocusRequested = false
        startWakeReadinessPolling(reason: "screensDidWake")
    }

    private func enterSleepWakeProtection(reason: String) {
        if !sleepWakeProtectionActive {
            // A fresh episode starts the ignored-event count; re-entry (loginwindow, then display
            // sleep) keeps counting the same episode.
            sleepWakeIgnoredEventCount = 0
        }
        sleepWakeProtectionActive = true
        wakeLauncherFocusRequested = false
        menuBarManager.setDimmed(true)
        // Key and modifier releases while the session is locked never reach the monitors: drop
        // the gesture and its held-key marks.
        zoneNavigationInterceptor.resetInputState()
        cancelZoneNavigation(reason: reason)
        // Same for hold-follow-up shortcuts: a lost release would leave a pending follow-up and
        // a stale chord-held mark that swallows every later press of that hotkey.
        cancelShortcutHoldFollowUp(reason: reason)
        hotkeyService.resetHoldInputState()
        // Same for the CmdTab and WinShot choosers, which commit their selection when their
        // modifiers are released: a lost release would commit it on some later modifier change.
        // Close them as Escape would.
        cmdTabController.cancel()
        if winShotChooserController.isActive {
            winShotChooserController.hide()
        }
        // A lost mouse release would leave what waits for it to run on some later click, a window
        // drag to end on one, and a grab holding the button. The drag ends now, without a drop
        // (AX is unreliable from here on), and the syncs after wake put its window in order.
        windowController.discardLeftMouseUpActions()
        if let windowId = windowController.currentDraggingWindowId {
            terminateManualGestureState(for: windowId)
            // As a drop would: the drag ends any manual resize, so the sync puts the window back.
            manualResizeDetachedWindowIds.remove(windowId)
        }
        mouseGestureInterceptor.abandonGesture()
        endWindowGrab()
        // Just-minimized marks are stale across sleep/lock, and modifier releases while the
        // session is locked never reach the monitors; drop the marks and their gestures.
        recentUserMinimizeTracker.clearAllMarks()
        cancelSleepSensitiveAsyncWork(reason: reason)
    }

    // MARK: - Core wake pipeline

    /// Polls for display, session, and frontmost-application readiness before running the wake pipeline.
    /// Matches SPECIFICATION-WAKE: wait until the main display is awake, the session is unlocked,
    /// and NSWorkspace reports a non-loginwindow application, polling in 0.5s increments.
    private func startWakeReadinessPolling(reason: String) {
        cancelWakeReadinessTimer(reason: "restarted")
        wakeReadinessPollingStartedAt = Date()
        wakeReadinessPollingAttemptCount = 0
        Logger.debug("SleepWake: wake readiness polling started (reason: \(reason), interval: 0.5s, leeway: 0.25s)")
        ZonogySignposts.pointsOfInterest.emitEvent("WakeReadinessPollingStart")

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + .milliseconds(500),
            repeating: .milliseconds(500),
            leeway: .milliseconds(250)
        )

        timer.setEventHandler { [weak self] in
            guard let self else { return }

            // If we've already completed the wake pipeline (or weren't asleep), stop polling.
            if !self.sleepWakeProtectionActive {
                self.cancelWakeReadinessTimer(reason: "cancelled (sleep/wake protection already inactive)")
                return
            }

            self.wakeReadinessPollingAttemptCount += 1
            if self.isWakeEnvironmentReady() {
                self.cancelWakeReadinessTimer(reason: "completed (environment ready)")
                self.executeSleepWakePipeline()
            }
        }

        wakeReadinessTimer = timer
        timer.resume()
    }

    /// Cancels any in-flight wake readiness timer and logs a concise polling summary when applicable.
    private func cancelWakeReadinessTimer(reason: String? = nil) {
        guard wakeReadinessTimer != nil else {
            return
        }
        wakeReadinessTimer?.cancel()
        wakeReadinessTimer = nil

        let attempts = wakeReadinessPollingAttemptCount
        wakeReadinessPollingAttemptCount = 0

        guard let startedAt = wakeReadinessPollingStartedAt else {
            return
        }
        wakeReadinessPollingStartedAt = nil

        let duration = Date().timeIntervalSince(startedAt)
        let durationString = String(format: "%.1f", duration)
        if let reason {
            ZonogySignposts.pointsOfInterest.emitEvent(
                "WakeReadinessPollingEnd",
                "attempts=\(attempts) duration=\(durationString, privacy: .public) reason=\(reason, privacy: .public)"
            )
            Logger.debug(
                "SleepWake: wake readiness polling ended " +
                "(attempts: \(attempts), duration: \(durationString)s, reason: \(reason))"
            )
        } else {
            ZonogySignposts.pointsOfInterest.emitEvent(
                "WakeReadinessPollingEnd",
                "attempts=\(attempts) duration=\(durationString, privacy: .public)"
            )
            Logger.debug(
                "SleepWake: wake readiness polling ended " +
                "(attempts: \(attempts), duration: \(durationString)s)"
            )
        }
    }

    /// Returns true when the display, session, and frontmost application are ready for Accessibility work.
    /// - Main display must not be asleep (CGDisplayIsAsleep == false). Asked live on every poll: the
    ///   cached `primaryScreenId` can name a display that went away while protection dropped display
    ///   changes, and CGDisplayIsAsleep can answer nonzero for such a display indefinitely.
    /// - Session must not be locked (CGSSessionScreenIsLocked == false)
    /// - NSWorkspace must be able to return a frontmost application
    private func isWakeEnvironmentReady() -> Bool {
        let displayAwake = CGDisplayIsAsleep(CGMainDisplayID()) == 0
        let screenLocked = isScreenLocked()

        guard displayAwake && !screenLocked else {
            return false
        }

        // Use NSWorkspace to check for frontmost application instead of AX API,
        // which can hang indefinitely with some apps (e.g., VS Code/Electron).
        guard let frontmostApplication = NSWorkspace.shared.frontmostApplication,
              !isLoginWindowApplication(frontmostApplication) else {
            return false
        }

        if launcherController.isActive, !wakeLauncherFocusRequested {
            wakeLauncherFocusRequested = true
            launcherController.makeKeyIfActive()
        }

        return true
    }

    /// Best-effort check for whether the session screen is locked using CGSessionCopyCurrentDictionary.
    /// If the dictionary or key is unavailable, we conservatively assume the screen is unlocked to
    /// avoid stalling the wake pipeline indefinitely.
    private func isScreenLocked() -> Bool {
        guard let sessionDict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let locked = sessionDict["CGSSessionScreenIsLocked"] as? Bool {
            return locked
        }
        return false
    }

    // MARK: - Wake pipeline implementation

    private func executeSleepWakePipeline() {
        Logger.debug("SleepWake: wake readiness satisfied; scheduling screen-topology refresh and recapture")

        if sleepWakeIgnoredEventCount > 0 {
            Logger.debug("SleepWake: ignored \(sleepWakeIgnoredEventCount) event(s) while protection was active")
        }
        // Mark screens as awake so external events are processed again.
        sleepWakeProtectionActive = false
        loginWindowIsActive = false
        menuBarManager.setDimmed(false)
        wakeActivationCatchUpPending = true

        // Reuse the same code path that handles display changes:
        // this rebuilds screen topology, minimizes windows on removed displays,
        // syncs windows to zones, and schedules recapture passes.
        scheduleScreenTopologyRefresh(reason: "wake", includesWake: true)
    }

    /// After wake, the first recapture pass that runs catches up on events that protection ignored,
    /// which can leave state the refresh and recapture do not cover. Both steps are skipped if the
    /// login screen has come back meanwhile, as the event handlers are.
    private func canCatchUpAfterWake() -> Bool {
        !sleepWakeProtectionActive && !enterLoginWindowProtectionIfFrontmost(reason: "wake-catch-up")
    }

    /// Before capture: applications that quit during protection get the usual quit handling, now
    /// that the wake refresh has rebuilt the display model. That refresh's sync has usually found
    /// their windows gone already, but it keeps records for their return, which cannot come, and
    /// their accessibility observers stay until this runs. A pid that a new process has taken since
    /// is left alone: what Zonogy tracks for it may be the new process's by now.
    internal func catchUpOnTerminationsIgnoredDuringProtection() {
        let terminated = applicationsTerminatedDuringProtection
        applicationsTerminatedDuringProtection.removeAll()
        for application in terminated where NSRunningApplication(processIdentifier: application.pid) == nil {
            handleApplicationTermination(application)
        }
    }

    /// Before capture: an application whose hide protection ignored (or whose minimize checks it cut
    /// short), and that is still hidden, gets the usual hide handling, so its windows are not placed (possibly displacing others) only to
    /// be minimized. Applications hidden otherwise (launched hidden, say) are left alone. An
    /// application none of whose windows has been captured yet keeps its record for a later pass:
    /// the hide handling acts on captured windows.
    internal func catchUpOnHidesIgnoredDuringProtection() {
        guard !applicationsHiddenDuringProtection.isEmpty, canCatchUpAfterWake() else {
            return
        }
        for pid in applicationsHiddenDuringProtection {
            guard let application = NSRunningApplication(processIdentifier: pid), application.isHidden else {
                applicationsHiddenDuringProtection.remove(pid)
                continue
            }
            guard windowController.allWindows.contains(where: { $0.backing.pid == pid }) else {
                continue
            }
            applicationsHiddenDuringProtection.remove(pid)
            handleApplicationHidden(application)
        }
    }

    /// After capture: the frontmost application, whose activation arrived while protection was
    /// still active, is handled as just activated (focus may have moved during protection).
    internal func catchUpOnActivationIgnoredDuringProtection() {
        guard wakeActivationCatchUpPending, canCatchUpAfterWake() else {
            return
        }
        wakeActivationCatchUpPending = false
        handleApplicationActivated(NSWorkspace.shared.frontmostApplication)
    }

    // MARK: - Sleep-sensitive async work cancellation

    /// Central cancellation funnel for timers/work items that must not run during sleep/wake protection.
    /// Any new delayed AX/window-state work should be cancelled from this path.
    internal func cancelSleepSensitiveAsyncWork(reason: String) {
        validationRetryManager.cancelAllValidationRetries()
        cancelFocusedWindowCheckRetry()
        cancelUnmanagedWindowEdgeDrag(reason: reason)
        externalZoneDropInterceptor.abandonGesture()
        winShotChooserController.cancelThumbnailDrag(reason: reason)
        dropAllPendingWinShotOpensAfterFullScreenExit(reason: reason)
        windowsLeavingFullScreenToMinimize.removeAll()
        cancelWakeReadinessTimer(reason: "cancelled (\(reason))")
        cancelWakeAXWindowPollingTimer(reason: reason)

        // AX/state pipelines that should not execute during sleep.
        windowController.cancelAllAccessibilityFrameRetries(reason: "sleep-sensitive-cancel-\(reason)")
        capturePipeline.cancelAllRetries()
        deferredMinimizationCoordinator.cancelAll(reason: reason)
        cancelAllPendingRecaptureWorkItems()
        cancelPendingScreenTopologyRefreshWork()
        cancelPendingFullScreenAsyncChecks()
        cancelFloatingZoneProtectionAsyncWork()
        cancelPendingWindowActivityRecord()

        // Clear suppression windows since they are no longer meaningful across sleep transitions.
        activityRecordingSuppressedUntil = nil
    }

    private func cancelWakeAXWindowPollingTimer(reason: String) {
        guard let timer = wakeAXWindowPollingTimer else {
            return
        }
        timer.cancel()
        wakeAXWindowPollingTimer = nil
        Logger.debug("SleepWake: cancelled AX window polling timer (reason: \(reason))")
    }

    private func cancelPendingScreenTopologyRefreshWork() {
        pendingScreenChangeWorkItem?.cancel()
        pendingScreenChangeWorkItem = nil
        pendingScreenChangeReason = nil
        pendingScreenChangeIncludesWake = false
        pendingScreenChangeDisplayIds.removeAll()
    }

    private func cancelPendingFullScreenAsyncChecks() {
        for workItem in fullScreenCheckWorkItemsByWindowId.values {
            workItem.cancel()
        }
        fullScreenCheckWorkItemsByWindowId.removeAll()

        for workItem in fullScreenCheckWorkItemsByElement.values {
            workItem.cancel()
        }
        fullScreenCheckWorkItemsByElement.removeAll()

        pendingFullScreenSpaceChangeWorkItem?.cancel()
        pendingFullScreenSpaceChangeWorkItem = nil
    }

    private func cancelFloatingZoneProtectionAsyncWork() {
        for workItem in floatingZoneProtectionExpirationWorkItems.values {
            workItem.cancel()
        }
        floatingZoneProtectionExpirationWorkItems.removeAll()
        floatingZoneProtectionDeadlines.removeAll()
    }

    // MARK: - Event gating helper

    /// Returns true when events should be ignored due to screens being asleep.
    /// Call this at the top of delegate handlers that respond to external notifications.
    /// `event` is only built for the first ignored event of a protection episode; the rest are
    /// counted and reported as a total when protection ends.
    internal func shouldIgnoreDueToSleepWake(event: @autoclosure () -> String) -> Bool {
        guard sleepWakeProtectionActive else {
            return false
        }
        sleepWakeIgnoredEventCount += 1
        if sleepWakeIgnoredEventCount == 1 {
            Logger.debug("SleepWake: ignoring \(event()) because sleep/wake protection is active; further ignored events are counted")
        }
        return true
    }
}
