import Foundation
import AppKit

/// Window recapture pipeline shared by screen-change and wake-from-sleep flows.
///
/// After display topology changes, wake-from-sleep, or an application moving a placed window off
/// the screen of its zone, this pipeline (postponed while the left mouse button is held or a
/// display change is pending):
/// 1. Captures any previously unseen windows from running applications
/// 2. Handles occupants found off the screen of their zone (see
///    AppController+ScreenDrift.swift): floating ones are minimized, and
///    tiled ones return to their zones with the sync below
/// 3. Places only tracked, unminimized, unzoned windows that this recapture
///    pass just validated as live. This avoids turning stale parked native-tab
///    identities into new zone occupants after wake.
extension AppController {
    /// Schedule a window recapture pass after the specified delay.
    /// Called from screen topology refresh (display changes and wake-from-sleep) and when an
    /// application moves a placed window off the screen of its zone. After wake, the first pass
    /// that runs also catches up on events that sleep/wake protection ignored: quits and hides
    /// before capture, the frontmost application's activation after.
    internal func scheduleWindowRecapture(delay: TimeInterval, reason: String) {
        // One pending pass per reason and delay: a new request replaces the pending one, so a
        // burst (an application moving windows, a held mouse button) runs a single pass, after it.
        let key = "\(reason)@\(delay)"
        pendingRecaptureWorkItems[key]?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.pendingRecaptureWorkItems[key] = nil

            // Try again later while the left mouse button is held (the user may be dragging or
            // resizing a window this pass could move) or a display change is still pending (the
            // pass would work against the old screen model). Checked again after the capture,
            // which can take a while, right before the pass starts moving windows.
            func postponed() -> Bool {
                guard !self.sleepWakeProtectionActive,
                      MouseButtons.isLeftMouseButtonDown() || self.pendingScreenChangeWorkItem != nil else {
                    return false
                }
                Logger.debug("Postponing \(reason) recapture (mouse button held or display change pending)")
                self.scheduleWindowRecapture(delay: self.recapturePostponeRetryInterval, reason: reason)
                return true
            }
            if postponed() {
                return
            }

            // Abort if screens went to sleep after this work item was scheduled, or the login
            // screen is back (its activation may not have been processed yet; this enters protection).
            guard !self.sleepWakeProtectionActive,
                  !self.enterLoginWindowProtectionIfFrontmost(reason: "\(reason)-recapture") else {
                Logger.debug("SleepWake: aborting \(reason) recapture because sleep/wake protection is active")
                return
            }

            self.catchUpOnTerminationsIgnoredDuringProtection()
            self.catchUpOnHidesIgnoredDuringProtection()

            Logger.debug("Attempting \(reason) recapture after \(delay) seconds")

            let (preCaptureManaged, prePlaceholders) = self.currentWindowCounts()

            // Recapture windows from all running applications
            let visibleBundleIds = self.bundleIdsWithVisibleWindows()
            var capturedCount = 0
            var recapturedLiveWindowIds = Set<Int>()
            for application in NSWorkspace.shared.runningApplications {
                guard self.shouldManage(application: application, visibleBundleIds: visibleBundleIds) else {
                    continue
                }

                // Capture windows, allowing existing ones to be returned
                let capturedWindows = self.captureWindows(
                    for: application,
                    notifyDelegate: true,
                    allowExisting: true
                )
                if !capturedWindows.isEmpty {
                    capturedCount += capturedWindows.count
                    recapturedLiveWindowIds.formUnion(
                        capturedWindows.compactMap { window in
                            WindowServerWindowList.frame(
                                for: window.backing.cgWindowId,
                                ownerPid: window.backing.pid
                            ) != nil ? window.windowId : nil
                        }
                    )
                    Logger.debug("Captured \(capturedWindows.count) windows for \(application.bundleIdentifier ?? "unknown") (pid \(application.processIdentifier))")
                }
            }

            if postponed() {
                return
            }

            // Occupants found off the screen of their zone: floating ones are minimized, tiled ones
            // return to their zones with the sync below.
            let minimizedDriftedCount = self.minimizeDriftedFloatingZoneOccupants(reason: reason)
            let driftedTiledCount = self.releaseTiledWindowsOffTheirZoneScreen(reason: reason)

            // Place any tracked but unzoned windows.
            // This intentionally does not sync per placement; we do one sync below
            // to avoid re-entrant churn while iterating recapture candidates.
            let placedUnzonedCount = self.placeTrackedButUnzonedWindows(
                reason: reason,
                allowedWindowIds: recapturedLiveWindowIds
            )

            // Sync if we captured new windows, handled drifted occupants, or placed unzoned ones.
            if capturedCount > 0 || minimizedDriftedCount > 0 || driftedTiledCount > 0 || placedUnzonedCount > 0 {
                self.syncWindowsToZones()
                // Log the result
                let (postCaptureManaged, postPlaceholders) = self.currentWindowCounts()

                Logger.debug("\(reason.capitalized) recapture after \(delay)s: captured \(capturedCount) windows, minimized \(minimizedDriftedCount) drifted floating, found \(driftedTiledCount) drifted tiled, placed \(placedUnzonedCount) unzoned, managed: \(preCaptureManaged) -> \(postCaptureManaged), placeholders: \(prePlaceholders) -> \(postPlaceholders)")
            }

            self.catchUpOnActivationIgnoredDuringProtection()
        }

        pendingRecaptureWorkItems[key] = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    /// Cancel all pending recapture work items. Called when screens go to sleep.
    internal func cancelAllPendingRecaptureWorkItems() {
        for workItem in pendingRecaptureWorkItems.values {
            workItem.cancel()
        }
        pendingRecaptureWorkItems.removeAll()
    }

    /// Places tracked windows that are unminimized, unzoned, and validated by
    /// the current recapture pass. Called after wake and screen changes to
    /// catch windows that were deminiaturized or created while events were
    /// suppressed without reviving stale tracked native-tab identities.
    /// Returns the number of windows placed.
    ///
    /// Candidates on full-screen-paused screens are not pre-filtered here: `placeNewWindow`
    /// arbitrates per-window via `decideNewWindowPlacement`: route either full-screen kind
    /// to an available target, restoring the origin's Space only for native full screen,
    /// or defer when no destination is available.
    @discardableResult
    internal func placeTrackedButUnzonedWindows(
        reason: String,
        allowedWindowIds: Set<Int>
    ) -> Int {
        withTrackedButUnzonedWindows(
            reason: reason,
            candidateKind: "recapture",
            allowedWindowIds: allowedWindowIds
        ) { window in
            Logger.debug("\(reason.capitalized): placing tracked but unzoned window \(window.windowId)")
            windowPlacementManager.placeNewWindow(window, requestSync: false)
        }
    }
}
