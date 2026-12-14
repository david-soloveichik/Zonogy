/// Full-screen tracking, parked-window placement, and Space restoration.
import AppKit
import ApplicationServices

struct FullScreenElementInfo: Equatable {
    let pid: pid_t
    let cgWindowId: CGWindowID
}

extension AppController {
    // MARK: - FullScreenTrackerDelegate
    func fullScreenTracker(_ tracker: FullScreenTracker, didChangeFullScreenStateFor displayId: CGDirectDisplayID) {
        updateFullScreenDebugOverlay(for: displayId)
        handleFullScreenPauseStateChange(for: displayId)
    }

    internal var isFullScreenDebugOverlayEnabledInSettings: Bool {
        DebugPreferencesStore.loadFullScreenOverlayEnabled()
    }

    internal func setFullScreenDebugOverlayEnabledFromSettings(_ enabled: Bool) {
        Logger.debug("FullScreenDebugOverlay: settings updated enabled=\(enabled)")
        DebugPreferencesStore.saveFullScreenOverlayEnabled(enabled)
        applyFullScreenDebugOverlayConfiguration(enabled: enabled)
    }

    /// Update the debug overlay for a specific display based on full-screen state.
    internal func updateFullScreenDebugOverlay(for displayId: CGDirectDisplayID) {
        guard let overlay = fullScreenDebugOverlay else { return }

        if fullScreenTracker.isFullScreen(displayId: displayId) {
            // Show orange frame around the screen
            guard let context = screenContexts[displayId] else {
                overlay.hideOverlay(for: displayId)
                return
            }

            // Convert screen bounds to accessibility coordinates for the overlay
            let cocoaBounds = context.descriptor.cocoaBounds
            let accessibilityBounds = CoordinateConversion.cocoaToAccessibility(
                cocoaFrame: cocoaBounds,
                primaryScreenBounds: primaryScreenBounds
            )
            overlay.setScreenFrame(displayId: displayId, screenFrame: accessibilityBounds)
        } else {
            overlay.hideOverlay(for: displayId)
        }
    }

    /// Update debug overlays for all screens.
    internal func updateAllFullScreenDebugOverlays() {
        guard fullScreenDebugOverlay != nil else { return }
        for displayId in screenContexts.keys {
            updateFullScreenDebugOverlay(for: displayId)
        }
    }

    private func applyFullScreenDebugOverlayConfiguration(enabled: Bool) {
        if enabled {
            if fullScreenDebugOverlay == nil {
                fullScreenDebugOverlay = FullScreenDebugOverlayController(primaryScreenBounds: screenContextStore.primaryScreenBounds)
            }
            updateAllFullScreenDebugOverlays()
            return
        }

        fullScreenDebugOverlay?.hideAll()
        fullScreenDebugOverlay = nil
    }

    internal func isScreenPausedForFullScreen(_ screenId: CGDirectDisplayID) -> Bool {
        fullScreenTracker.isFullScreen(displayId: screenId)
    }

    /// Returns `true` when `screenId` is paused for a native macOS full-screen window — the
    /// green-button variety that lives in its own dedicated Space.
    ///
    /// The tracker's `isNativeFullScreen` flag (set from AX `AXFullScreen`) is the primary
    /// signal; the CGS Space membership re-check is defensive duplication of the tracker's
    /// invariants (the tracker's on-screen filter already keeps that flag honest). It can be
    /// dropped without changing behavior — see SPECIFICATION-IMPLEMENTATION.md for the
    /// load-bearing vs defensive split.
    internal func isNativeFullScreenPause(screenId: CGDirectDisplayID) -> Bool {
        guard let info = fullScreenTracker.fullScreenWindowInfo(for: screenId),
              info.isNativeFullScreen else {
            return false
        }
        return SpaceQueries.isWindowInNativeFullScreenSpace(cgWindowId: info.cgWindowId)
    }

    /// True when `managed` is the window holding some display in full-screen pause, or a window
    /// leaving full-screen to be minimized (see AppController+DisplayRemoval.swift). macOS
    /// controls that window's frame, so Zonogy cannot place it into a zone.
    internal func isTrackedFullScreenWindow(_ managed: ManagedWindow) -> Bool {
        let cgWindowId = CGWindowID(managed.backing.cgWindowId)
        return windowsLeavingFullScreenToMinimize.contains(cgWindowId)
            || fullScreenTracker.displayId(forCgWindowId: cgWindowId, pid: managed.backing.pid) != nil
    }

    /// True when `managed` is parked behind a full-screen Space: placed on a display whose
    /// current Space is a full-screen one, without being the full-screen window itself. Such a
    /// window is visible nowhere — effectively minimized in the user's model — and raising it in
    /// place would pull its display out of full screen.
    internal func isWindowBehindFullScreenSpace(_ managed: ManagedWindow) -> Bool {
        guard managed.isPlacedInZone,
              let screenId = managed.screenDisplayId,
              SpaceQueries.isDisplayShowingFullScreenSpace(displayId: screenId) == true else {
            return false
        }
        return !isTrackedFullScreenWindow(managed)
    }

    /// True when selecting `managed` places it into the targeted zone even though it is already
    /// placed: it is parked behind a full-screen Space (effectively minimized), and the targeted
    /// destination's display is confirmed to be showing a regular Space to receive it. When it is
    /// not (every display is full screen, or the state cannot be read), the selection does nothing:
    /// showing the window would pull a display out of full screen only for the parked-Space
    /// invariant to bounce it back. The one decision shared by the activation gates, CmdTab's
    /// target-restoration classification, and DockMenus' retarget, so they always agree.
    internal func selectionPlacesWindowParkedBehindFullScreen(_ managed: ManagedWindow) -> Bool {
        isWindowBehindFullScreenSpace(managed) && isTargetedDisplayAvailableForPlacement()
    }

    /// Whether `managed` is placed in a zone the user can currently see. A window parked behind
    /// a full-screen Space is placed but effectively minimized, so the switchers list it — and
    /// treat it — like a minimized window (no placed-window glyph, selection places it).
    internal func isWindowVisiblyPlaced(_ managed: ManagedWindow) -> Bool {
        managed.isPlacedInZone && !isWindowBehindFullScreenSpace(managed)
    }

    /// A managed window raised from behind a full-screen Space by something outside Zonogy
    /// (another launcher, a notification, the app itself) pulls its display out of full screen.
    /// Applies the effectively-minimized rule after the fact: place the window into the targeted
    /// zone — the move brings it to the visible display — and re-raise the origin's full-screen
    /// window so the display returns to its full-screen Space. Zonogy's own selection paths
    /// never arrive here: they move the window to a visible display before focusing it. When
    /// no visible destination exists (everything is full screen) the rescue stands down and
    /// the parked-Space invariant enforcer bounces the display back. External raises during
    /// Zonogy's brief bulk operations (activity suppression) are likewise left to the enforcer,
    /// which restores the invariant without placing.
    internal func rescueWindowRaisedFromBehindFullScreen(_ managed: ManagedWindow) {
        guard selectionPlacesWindowParkedBehindFullScreen(managed) else {
            return
        }
        let originScreenId = managed.screenDisplayId
        guard let destination = targetedZoneManager.targetedDestination else {
            return
        }
        Logger.debug(
            "Window \(managed.windowId) was raised from behind a full-screen Space; " +
                "placing it into the targeted zone and returning its display to full screen"
        )
        windowPlacementManager.placeWindow(
            managed,
            into: destination,
            reason: "behind-full-screen-raise",
            forceRetargetAfterFill: false
        )
        if let originScreenId {
            restoreNativeFullScreenSpaceAfterPartialPause(originScreenId: originScreenId)
        }
    }

    /// A destination must be unpaused and showing a regular Space. Non-native presentations
    /// use regular Spaces, and native exits can clear their pause before the Space switch ends.
    internal func isTargetedDisplayAvailableForPlacement() -> Bool {
        targetedZoneManager.ensureTargetedZone(reason: "full-screen-placement")
        guard let destination = targetedZoneManager.targetedDestination,
              !isScreenPausedForFullScreen(destination.screenId) else {
            return false
        }
        return SpaceQueries.isDisplayShowingFullScreenSpace(displayId: destination.screenId) == false
    }

    /// Invariant: while a display's native full-screen Space exists, the regular Space parked
    /// behind it is not shown — Zonogy overrides native Spaces, so even a deliberate switch there
    /// bounces back. Runs after the debounced Space-change rescan, so it sees a freshly
    /// reconciled tracker, and re-raises the full-screen window of any display currently showing
    /// its parked Space. It never places anything: a raise-driven switch was already rescued by
    /// the focus path, so a remaining violation has no window to relocate. Even an unmanaged
    /// dialog raised from behind (a save prompt) bounces back with its Space — the user exits
    /// full screen to reach it. Tolerated exception: a display whose chosen WinShot arrangement
    /// is still leaving full screen.
    internal func enforceHiddenParkedSpaces(reason: String) {
        for (screenId, info) in fullScreenTracker.fullScreenWindows {
            guard info.isNativeFullScreen,
                  !pendingFullScreenRestores.contains(screenId),
                  SpaceQueries.isWindowInNativeFullScreenSpace(cgWindowId: info.cgWindowId),
                  SpaceQueries.isDisplayShowingFullScreenSpace(displayId: screenId) == false,
                  pendingWinShotOpensAfterFullScreenExit[screenId] == nil else {
                continue
            }
            Logger.debug(
                "Screen \(screenContextStore.loggingIndex(for: screenId)) is showing the Space parked " +
                    "behind its full-screen window (\(reason)); returning it to full screen"
            )
            restoreNativeFullScreenSpaceAfterPartialPause(originScreenId: screenId)
        }
    }

    /// Returns a display to its full-screen Space, coalescing repeated requests for a queued
    /// activation. Reuses activity suppression to guard against rescuing sibling windows in
    /// response to the restoration's own focus events.
    internal func restoreNativeFullScreenSpaceAfterPartialPause(originScreenId: CGDirectDisplayID) {
        let reason = "native-full-screen-space-restore"
        guard pendingFullScreenRestores.insert(originScreenId).inserted else {
            Logger.debug("Partial-pause restore: sharing queued restore on screen \(screenContextStore.loggingIndex(for: originScreenId))")
            return
        }
        guard let info = fullScreenTracker.fullScreenWindowInfo(for: originScreenId),
              info.isNativeFullScreen,
              SpaceQueries.isWindowInNativeFullScreenSpace(cgWindowId: info.cgWindowId) else {
            let screenIndex = screenContextStore.loggingIndex(for: originScreenId)
            Logger.debug(
                "Partial-pause restore: skipped on screen \(screenIndex) " +
                    "(no longer in native full-screen mode)"
            )
            pendingFullScreenRestores.remove(originScreenId)
            return
        }
        let screenIndex = screenContextStore.loggingIndex(for: originScreenId)
        let bundleDesc = info.bundleIdentifier ?? "unknown"
        Logger.debug(
            "Partial-pause restore: re-raising full-screen window (CGWindowID \(info.cgWindowId), bundle: \(bundleDesc)) " +
                "to switch screen \(screenIndex) back to its full-screen Space"
        )
        scheduleActivityRecordingSuppression(reason: reason)
        // No window ID: the switch back to the full-screen Space is known to follow the plain
        // make-main, raise, activate sequence, not the window-server activation.
        scheduleWindowRaise(
            pid: info.pid,
            element: info.element,
            logPrefix: "Partial-pause restore",
            reason: reason,
            afterRaise: { [weak self] in
                guard let self else { return }
                // Queueing and AX calls can consume the initial protection period. Refresh the
                // existing deadline after activation to cover its delayed focus notifications.
                self.scheduleActivityRecordingSuppression(reason: reason)
                self.pendingFullScreenRestores.remove(originScreenId)
            }
        )
    }

    /// Focus can reveal a missed full-screen exit, but cannot establish one on its own.
    /// Keep the pause while the recorded native Space or non-native presentation still exists.
    internal func repairFullScreenPauseStateFromFocusedWindowIfNeeded(
        focusedWindow: AXUIElement,
        pid: pid_t,
        screenId: CGDirectDisplayID,
        reason: String
    ) {
        guard isScreenPausedForFullScreen(screenId) else {
            return
        }

        let treatAsFullScreen = shouldTreatAXUnknownWindowAsFullScreen(
            element: focusedWindow,
            pid: pid,
            screenDisplayId: screenId
        )
        let focusedClaimsFullScreen = FullScreenTracker.isWindowFullScreen(element: focusedWindow) || treatAsFullScreen
        guard !focusedClaimsFullScreen else {
            return
        }

        if let info = fullScreenTracker.fullScreenWindowInfo(for: screenId),
           info.isNativeFullScreen,
           SpaceQueries.isWindowInNativeFullScreenSpace(cgWindowId: info.cgWindowId) {
            let screenIndex = screenContextStore.loggingIndex(for: screenId)
            Logger.debug(
                "FullScreenTracker: keeping native full-screen pause on screen \(screenIndex) " +
                    "(focused window not FS but recorded FS window still in native FS Space) (reason: \(reason))"
            )
            return
        }

        if let info = fullScreenTracker.fullScreenWindowInfo(for: screenId),
           !info.isNativeFullScreen {
            if shouldTreatAXUnknownWindowAsFullScreen(
                   element: info.element,
                   pid: info.pid,
                   screenDisplayId: screenId
               ),
               FullScreenTracker.isWindowOnScreen(cgWindowId: info.cgWindowId) != false {
                return
            }
            // The presentation's application did not answer, so whether it still shows is unknown.
            if AXUnavailableApps.contains(info.pid) {
                return
            }
        }

        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug(
            "FullScreenTracker: clearing stale full-screen pause on screen \(screenIndex) " +
                "because its recorded full-screen window is no longer present (reason: \(reason))"
        )
        fullScreenTracker.clearFullScreenState(displayId: screenId, reason: "focused-window-not-full-screen-\(reason)")
    }

    /// Stop tracking an application's full-screen windows: it terminated, or Zonogy no longer
    /// manages it.
    internal func forgetFullScreenWindows(ofPid pid: pid_t) {
        clearFullScreenElementCache(for: pid)
        fullScreenTracker.forgetApplication(pid: pid)
    }

    /// Notify full-screen tracker that a specific window closed.
    internal func notifyFullScreenTrackerOfWindowClose(windowId: Int) {
        fullScreenTracker.windowDidClose(windowId: windowId)
    }

    /// Notify full-screen tracker that a specific window closed (managed or unmanaged).
    internal func notifyFullScreenTrackerOfWindowClose(cgWindowId: CGWindowID, pid: pid_t) {
        fullScreenTracker.windowDidClose(cgWindowId: cgWindowId, pid: pid)
    }

    /// Check full-screen state for a window after resize.
    /// Called when kAXResizedNotification is received for a managed window.
    internal func checkWindowFullScreenState(windowId: Int) {
        guard let managed = windowController.window(withId: windowId) else {
            return
        }

        let screenDisplayId = detectScreenId(for: managed.backing.element) ?? managed.screenDisplayId
        checkWindowFullScreenState(
            element: managed.backing.element,
            pid: managed.backing.pid,
            windowId: windowId,
            cgWindowId: CGWindowID(managed.backing.cgWindowId),
            screenDisplayIdHint: screenDisplayId
        )
    }

    /// Debounce full-screen state checks for a managed window during resize bursts.
    internal func queueFullScreenCheck(windowId: Int) {
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.fullScreenCheckWorkItemsByWindowId.removeValue(forKey: windowId)
            self.checkWindowFullScreenState(windowId: windowId)
        }
        fullScreenCheckWorkItemsByWindowId[windowId]?.cancel()
        fullScreenCheckWorkItemsByWindowId[windowId] = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + fullScreenCheckDebounceInterval, execute: workItem)
    }

    /// Debounce full-screen state checks for an unmanaged window during resize bursts.
    internal func queueFullScreenCheck(element: AXUIElement, pid: pid_t) {
        let elementKey = AccessibilityElementKey(element: element)
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.fullScreenCheckWorkItemsByElement.removeValue(forKey: elementKey)
            self.checkWindowFullScreenState(element: element, pid: pid)
        }
        fullScreenCheckWorkItemsByElement[elementKey]?.cancel()
        fullScreenCheckWorkItemsByElement[elementKey] = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + fullScreenCheckDebounceInterval, execute: workItem)
    }

    /// Debounce a full-screen rescan after the active space changes.
    internal func scheduleFullScreenRescanForSpaceChange() {
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingFullScreenSpaceChangeWorkItem = nil
            Logger.debug("FullScreenTracker: refreshing full-screen state after active space change")
            self.scanAllWindowsForFullScreenState()
            self.runFocusedWindowCheck()
            self.enforceHiddenParkedSpaces(reason: "space-change")
            if self.placeTrackedButUnzonedWindowsAfterFullScreenExit() > 0 {
                self.syncWindowsToZones()
            }
        }

        pendingFullScreenSpaceChangeWorkItem?.cancel()
        pendingFullScreenSpaceChangeWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + fullScreenSpaceChangeDebounceInterval, execute: workItem)
    }

    /// Check full-screen state for an arbitrary window element.
    internal func checkWindowFullScreenState(element: AXUIElement, pid: pid_t) {
        checkWindowFullScreenState(
            element: element,
            pid: pid,
            windowId: nil,
            cgWindowId: resolveCgWindowId(for: element),
            screenDisplayIdHint: nil
        )
    }

    /// Scan all eligible windows for their full-screen state.
    /// Called at startup and after display reconfiguration to detect windows
    /// that are already in full-screen mode.
    internal func scanAllWindowsForFullScreenState() {
        guard windowController.ensureAccessibilityPermissions() else {
            return
        }

        // Batch updates so a rescan (especially after a space change) cannot transiently
        // unpause then re-pause a screen while we are still enumerating windows.
        holdingFullScreenPauseChanges(scanWindowsForFullScreenState)
    }

    /// Runs `body` with the full-screen tracker's pause changes held, then handles each display
    /// whose pause differs from before, so a display that `body` releases and pauses again sees no
    /// change. A call made while changes are held joins the holding call.
    internal func holdingFullScreenPauseChanges(_ body: () -> Void) {
        guard let delegate = fullScreenTracker.delegate else {
            body()
            return
        }
        let previousFullScreenDisplayIds = fullScreenTracker.fullScreenDisplayIds
        fullScreenTracker.delegate = nil
        defer { fullScreenTracker.delegate = delegate }

        body()
        updateAllFullScreenDebugOverlays()

        let changedDisplayIds = previousFullScreenDisplayIds.symmetricDifference(fullScreenTracker.fullScreenDisplayIds)
        for displayId in changedDisplayIds {
            updateFullScreenDebugOverlay(for: displayId)
            handleFullScreenPauseStateChange(for: displayId)
        }
    }

    private func scanWindowsForFullScreenState() {
        var observedWindowIds: Set<CGWindowID> = []

        for managed in windowController.allWindows {
            let cgWindowId = CGWindowID(managed.backing.cgWindowId)
            observedWindowIds.insert(cgWindowId)
            checkWindowFullScreenState(windowId: managed.windowId)
        }

        for application in NSWorkspace.shared.runningApplications {
            guard shouldManage(application: application) else {
                continue
            }

            let pid = application.processIdentifier
            let appElement = windowController.accessibilityWatcher.applicationElement(for: pid)
            _ = windowController.accessibilityWatcher.ensureObserver(
                for: pid,
                appElement: appElement,
                bundleIdentifier: application.bundleIdentifier
            )

            let windowElements = windowElements(for: appElement)
            for element in windowElements {
                guard let cgWindowId = resolveCgWindowId(for: element) else {
                    continue
                }
                if observedWindowIds.contains(cgWindowId) {
                    continue
                }
                windowController.accessibilityWatcher.registerWindowNotifications(for: element, pid: pid)
                checkWindowFullScreenState(
                    element: element,
                    pid: pid,
                    windowId: nil,
                    cgWindowId: cgWindowId,
                    screenDisplayIdHint: nil
                )
            }
        }
    }

    private func checkWindowFullScreenState(
        element: AXUIElement,
        pid: pid_t,
        windowId: Int?,
        cgWindowId: CGWindowID?,
        screenDisplayIdHint: CGDirectDisplayID?
    ) {
        guard let application = NSRunningApplication(processIdentifier: pid),
              shouldManage(application: application) else {
            return
        }

        // A window leaving full-screen to be minimized (see AppController+DisplayRemoval.swift)
        // pauses no display, so the display that received its full-screen Space keeps working.
        guard let resolvedCgWindowId = cgWindowId,
              !windowsLeavingFullScreenToMinimize.contains(resolvedCgWindowId) else {
            return
        }

        // Display resolution: prefer the caller hint, then live AX detection. If neither is
        // available, anchor a tracked native FS window to its existing recorded display
        // (its FS Space is just inactive). Otherwise fall back to the primary display. The
        // CGS Space membership check here is defensive — the tracker entry alone is enough,
        // but the extra confirmation costs little and fails closed.
        let resolvedDisplayId: CGDirectDisplayID = {
            if let screenDisplayIdHint { return screenDisplayIdHint }
            if let detected = detectScreenId(for: element) { return detected }
            if let cachedDisplayId = fullScreenTracker.displayId(forCgWindowId: resolvedCgWindowId, pid: pid),
               let info = fullScreenTracker.fullScreenWindowInfo(for: cachedDisplayId),
               info.isNativeFullScreen,
               SpaceQueries.isWindowInNativeFullScreenSpace(cgWindowId: resolvedCgWindowId) {
                return cachedDisplayId
            }
            return primaryScreenId
        }()
        let resolvedBundleId = windowController.applicationExceptionPolicy.bundleIdentifier(of: application)

        let elementKey = AccessibilityElementKey(element: element)
        fullScreenElementCache[elementKey] = FullScreenElementInfo(pid: pid, cgWindowId: resolvedCgWindowId)

        let treatAsFullScreen = shouldTreatAXUnknownWindowAsFullScreen(
            element: element,
            pid: pid,
            screenDisplayId: resolvedDisplayId
        )

        fullScreenTracker.handleWindowFullScreenStateChange(
            windowId: windowId,
            cgWindowId: resolvedCgWindowId,
            element: element,
            pid: pid,
            bundleIdentifier: resolvedBundleId,
            screenDisplayId: resolvedDisplayId,
            treatAsFullScreen: treatAsFullScreen
        )
    }

    internal func resolveCgWindowId(for element: AXUIElement) -> CGWindowID? {
        var cgWindowId: CGWindowID = 0
        let status = AXCall.getWindow(element, &cgWindowId)
        guard status == .success, cgWindowId != 0 else {
            return nil
        }
        return cgWindowId
    }

    private func clearFullScreenElementCache(for pid: pid_t) {
        let keysToRemove = fullScreenElementCache.compactMap { entry in
            entry.value.pid == pid ? entry.key : nil
        }
        for key in keysToRemove {
            fullScreenElementCache.removeValue(forKey: key)
            if let workItem = fullScreenCheckWorkItemsByElement.removeValue(forKey: key) {
                workItem.cancel()
            }
        }
    }

    internal func shouldTreatAXUnknownWindowAsFullScreen(
        element: AXUIElement,
        pid: pid_t,
        screenDisplayId: CGDirectDisplayID
    ) -> Bool {
        let policy = windowController.applicationExceptionPolicy
        guard let bundleIdentifier = policy.bundleIdentifier(ofPid: pid),
              policy.treatsAXUnknownFullWidthAsFullScreen(forBundleIdentifier: bundleIdentifier) else {
            return false
        }

        var subroleValue: CFTypeRef?
        let subroleStatus = AXCall.copyAttribute(element, kAXSubroleAttribute as CFString, &subroleValue)
        guard subroleStatus == .success,
              let subrole = subroleValue as? String,
              subrole == "AXUnknown" else {
            return false
        }

        guard let position = ManagedWindow.copyCGPointValue(element: element, attribute: kAXPositionAttribute as CFString),
              let size = ManagedWindow.copyCGSizeValue(element: element, attribute: kAXSizeAttribute as CFString),
              let context = screenContexts[screenDisplayId] else {
            return false
        }

        let accessibilityFrame = CGRect(origin: position, size: size)
        let screenFrame = context.descriptor.accessibilityToScreen(accessibilityFrame)
        let screenWidth = context.descriptor.cocoaBounds.width

        if screenFrame.width == screenWidth {
            // AppKit's native full-screen toolbar can also be a full-width AXUnknown
            // window. It is part of the native Space, not a separate presentation.
            if let cgWindowId = resolveCgWindowId(for: element),
               SpaceQueries.isWindowInNativeFullScreenSpace(cgWindowId: cgWindowId) {
                return false
            }
            let screenIndex = screenContextStore.loggingIndex(for: screenDisplayId)
            Logger.debug(
                "FullScreenTracker: treating AXUnknown window as full-screen on screen \(screenIndex) " +
                    "(bundle \(bundleIdentifier), width \(screenFrame.width) == screen \(screenWidth))"
            )
            return true
        }

        return false
    }

    private func windowElements(for appElement: AXUIElement) -> [AXUIElement] {
        var windowsObject: CFTypeRef?
        let status = AXCall.copyAttribute(appElement, kAXWindowsAttribute as CFString, &windowsObject)
        guard status == .success, let windowsObject else {
            return []
        }

        return AXCall.elementArray(from: windowsObject) ?? []
    }

    private func handleFullScreenPauseStateChange(for displayId: CGDirectDisplayID) {
        // A pause change alters which screens are navigable; an in-flight gesture's snapshot
        // would keep offering (or hiding) that screen's zones, so drop it.
        cancelZoneNavigationForTopologyChange(reason: "full-screen-pause-change")
        let isFullScreen = fullScreenTracker.isFullScreen(displayId: displayId)

        if isFullScreen {
            captureWinShotSnapshotOnFullScreenPauseIfNeeded(on: displayId)
            if launcherController.isActive,
               let targetScreenId = targetedScreenId(),
               targetScreenId == displayId {
                launcherController.hide()
                Logger.debug(
                    "Launcher: Hidden because screen \(screenContextStore.loggingIndex(for: displayId)) " +
                        "entered full-screen"
                )
            }
            if cmdTabController.isActive,
               let targetScreenId = targetedScreenId(),
               targetScreenId == displayId {
                cmdTabController.hideForExternalInterruption()
                Logger.debug(
                    "CmdTab: Hidden because screen \(screenContextStore.loggingIndex(for: displayId)) " +
                        "entered full-screen"
                )
            }

            placeholderCoordinator.clearPlaceholdersForScreen(displayId)
            targetedZoneManager.ensureTargetedZone(reason: "full-screen-entered")
            refreshIndicators()
            refreshResizeHandles()

            if launcherController.isActive,
               let targetScreenId = targetedScreenId(),
               isScreenPausedForFullScreen(targetScreenId) {
                launcherController.hide()
                Logger.debug("Launcher: Hidden because target screen entered full-screen")
            }
            if cmdTabController.isActive,
               let targetScreenId = targetedScreenId(),
               isScreenPausedForFullScreen(targetScreenId) {
                cmdTabController.hideForExternalInterruption()
                Logger.debug("CmdTab: Hidden because target screen entered full-screen")
            }
        } else {
            _ = placeTrackedButUnzonedWindowsAfterFullScreenExit()
            // Re-sync to restore placeholders and indicators on the screen that exited full-screen.
            syncWindowsToZones()
            attemptPendingWinShotOpenAfterFullScreenExit(on: displayId, reason: "full-screen-exited")
        }
    }

    /// Retry deferred ordinary windows from any display once a destination becomes available.
    /// The Space-change rescan also calls this: a native pause can clear before its Space exits.
    @discardableResult
    private func placeTrackedButUnzonedWindowsAfterFullScreenExit() -> Int {
        guard isTargetedDisplayAvailableForPlacement() else {
            return 0
        }

        let baseReason = "full-screen-exited"
        let placedCount = withTrackedButUnzonedWindows(
            reason: baseReason,
            candidateKind: "full-screen-exit"
        ) { window in
            guard !isTrackedFullScreenWindow(window),
                  !FullScreenTracker.isWindowFullScreen(element: window.backing.element),
                  // A failed read says nothing about full screen.
                  !AXUnavailableApps.contains(window.backing.pid),
                  // Reuse recapture's live-window check to exclude stale parked tab identities.
                  WindowServerWindowList.frame(
                      for: window.backing.cgWindowId, ownerPid: window.backing.pid
                  ) != nil else { return }

            windowPlacementManager.placeNewWindow(window, requestSync: false)
        }

        if placedCount > 0 {
            Logger.debug("Full-screen exit placed \(placedCount) deferred window(s) into available zones")
        }

        return placedCount
    }
}
