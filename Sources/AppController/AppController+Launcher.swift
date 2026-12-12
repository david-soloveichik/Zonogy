/// Handles Launcher actions, including window selection and app launches shared with DockMenus.
import AppKit
import ApplicationServices

extension AppController: LauncherControllerDelegate {
    // MARK: - Row drags

    func launcherController(_ controller: LauncherController, beginDrag payload: LauncherDragPayload) -> LauncherDragPayload? {
        switch payload {
        case .managedWindow(let window, _):
            guard beginCursorDrivenWindowDrag(for: window) else {
                return nil
            }
            Logger.debug("Launcher: drag began for payload \(private: payload.previewTitle)")
            return payload
        case .application(let item):
            if let preferredWindow = preferredDragWindowItem(forAppURL: item.url, placedMainWindowYields: true) {
                if beginCursorDrivenWindowDrag(for: preferredWindow) {
                    Logger.debug("Launcher: drag began for payload \(private: preferredWindow.title)")
                    // Resolve to a managedWindow drag, but carry the originating app URL so
                    // an Option-held drop can switch to a new-window action without having
                    // to rediscover the URL from the window's bundle identifier.
                    return .managedWindow(preferredWindow, appURL: item.url)
                }
            }

            beginCursorDrivenLaunchTargetDrag()
            Logger.debug("Launcher: drag began for payload \(private: payload.previewTitle)")
            return payload
        case .launchableItem:
            beginCursorDrivenLaunchTargetDrag(zoneDropPolicy: .emptyZonesOnlyUnlessGestureModifiers)
            Logger.debug("Launcher: drag began for payload \(private: payload.previewTitle)")
            return payload
        }
    }

    func launcherControllerDidUpdateDrag(_ controller: LauncherController, cursorPointAX: CGPoint?) {
        dragDropCoordinator.updateCursorDrivenDragSession(cursorPointAX: cursorPointAX)
    }

    func launcherControllerDidCancelDrag(_ controller: LauncherController) {
        Logger.debug("Launcher: drag cancelled by user (Escape)")
        dragDropCoordinator.tearDownDragSession()
    }

    func launcherController(_ controller: LauncherController, didEndDrag payload: LauncherDragPayload, cursorPointAX: CGPoint?) -> Bool {
        Logger.debug("Launcher: drag ended for payload \(private: payload.previewTitle)")

        let optionHeldAtDrop = NSEvent.modifierFlags.contains(.option)

        switch payload {
        case .managedWindow(let window, let appURL):
            // Option toggles to new-window only when the drag was resolved from an app row
            // (appURL is non-nil); direct window-list-mode drags ignore Option even if held.
            if optionHeldAtDrop, let appURL {
                Logger.debug("Launcher: Option held at drop — switching to new-window for \(appURL.lastPathComponent)")
                return performCursorDrivenNewWindowDrop(
                    for: appURL,
                    cursorPointAX: cursorPointAX,
                    reason: "launcher-option-drag"
                )
            }
            return performCursorDrivenManagedWindowDrop(
                for: window,
                cursorPointAX: cursorPointAX,
                reason: "launcher-drag"
            )
        case .application(let item):
            if optionHeldAtDrop {
                Logger.debug("Launcher: Option held at drop — switching to new-window for \(item.displayName)")
                return performCursorDrivenNewWindowDrop(
                    for: item.url,
                    cursorPointAX: cursorPointAX,
                    reason: "launcher-option-drag"
                )
            }
            return performCursorDrivenAppDrop(
                for: item.url,
                cursorPointAX: cursorPointAX,
                reason: "launcher-drag"
            )
        case .launchableItem(let item):
            return performCursorDrivenLaunchableDrop(
                items: [ExternalDropItem(url: item.url)],
                cursorPointAX: cursorPointAX,
                reason: "launcher-drag"
            )
        }
    }

    // MARK: - Selection and placement

    func launcherController(_ controller: LauncherController, didSelectWindow window: LauncherWindowItem) {
        handleWindowSelection(window, activateInPlace: false)
    }

    /// Handles window selection from Launcher or DockMenu.
    ///
    /// - Parameters:
    ///   - window: The selected window item.
    ///   - activateInPlace: If true (DockMenus mode), windows already in a zone and not minimized
    ///     are activated without being moved to the targeted zone. A full-screen window is always
    ///     activated in place, zoned or not.
    @discardableResult
    internal func handleWindowSelection(
        _ window: LauncherWindowItem,
        activateInPlace: Bool
    ) -> CmdTabTemporaryTargetPolicy.SelectionAction {
        // Completing an explicit selection means the user has moved past whatever they just
        // minimized; stop skipping those windows in CmdTab's initial selection.
        recentUserMinimizeTracker.clearAllMarks()

        // First, try to use the managed window if Zonogy already knows about it
        if let managedWindowId = window.managedWindowId,
           let managed = windowController.window(withId: managedWindowId) {
            return selectManagedWindow(managed, activateInPlace: activateInPlace)
        }

        // Window no longer tracked (removed between item construction and selection) -
        // focus via Accessibility API and let Zonogy recapture it
        focusWindowViaAccessibility(window)
        return .selectionUntracked
    }

    /// Selects a managed window for the Launcher, DockMenus, or CmdTab: activates it in place where
    /// `activateInPlace` allows (see `handleWindowSelection`), otherwise unminimizes or moves it
    /// into the targeted zone.
    @discardableResult
    private func selectManagedWindow(
        _ managed: ManagedWindow,
        activateInPlace: Bool
    ) -> CmdTabTemporaryTargetPolicy.SelectionAction {
        // macOS controls a full-screen window's frame, so selecting it can only activate it.
        // (The Launcher and DockMenus leave it out of their lists, but a list can predate the
        // window's switch to full screen.)
        if isTrackedFullScreenWindow(managed) {
            Logger.debug("Launcher: window \(managed.windowId) is full screen, activating in place")
            activateWindow(managed)
            return .activatedInPlace
        }

        // A window parked behind a full-screen Space is effectively minimized, and one
        // observation decides its disposition for every caller (including the Launcher's
        // plain move): never activated in place (that would pull its display out of full
        // screen), placed only onto a destination confirmed to show a regular Space, and
        // otherwise ignored — showing it anywhere would just be bounced back by the
        // parked-Space invariant.
        let behindFullScreen = isWindowBehindFullScreenSpace(managed)
        if !behindFullScreen && activateInPlace && managed.isPlacedInZone {
            Logger.debug("Launcher: window \(managed.windowId) already in zone, activating in place")
            activateWindow(managed)
            return .activatedInPlace
        }

        targetedZoneManager.ensureTargetedZone(reason: "launcher-selection")
        let destination = targetedZoneManager.targetedDestination
        if behindFullScreen {
            guard let destination,
                  SpaceQueries.isDisplayShowingFullScreenSpace(displayId: destination.screenId) == false else {
                Logger.debug("Launcher: window \(managed.windowId) is behind a full-screen Space with no visible destination; ignoring selection")
                return .ignored
            }
            Logger.debug("Launcher: window \(managed.windowId) is behind a full-screen Space; placing into the targeted zone")
        }
        let targetInfo = destination.flatMap { prePositionFrame(for: managed, in: $0) }

        // Unminimize if needed - pre-position BEFORE unminimizing for smooth animation.
        // Do not assign a minimized window to a zone; the deminiaturize notification will place it.
        let isMinimized = managed.isMinimizedPerAccessibility
        if declineSelectionIfApplicationNotAnswering(managed) {
            return .ignored
        }
        if isMinimized {
            unminimizeWithPrePositioning(
                managed,
                targetFrame: targetInfo?.frame,
                on: targetInfo?.descriptor,
                reason: "launcher",
                focusAfterPlacement: true
            )
            return .placed
        }
        guard let destination else {
            activateWindow(managed)
            return .activatedInPlace
        }
        placeChosenWindow(managed, into: destination, isDrop: false, reason: "launcher-selection")
        return .placed
    }

    /// An application that is not answering cannot say whether a selected window is minimized, and
    /// placing a minimized window would book an invisible occupant: tells the user instead and
    /// returns true. Call after reading the window's minimized state, so a read that just timed
    /// out counts.
    internal func declineSelectionIfApplicationNotAnswering(_ managed: ManagedWindow) -> Bool {
        guard AXUnavailableApps.contains(managed.backing.pid) else {
            return false
        }
        let appName = NSRunningApplication(processIdentifier: managed.backing.pid)?.localizedName ?? "The application"
        Logger.debug("Window selection: \(appName) (pid \(managed.backing.pid)) is not answering; ignoring selection of window \(managed.windowId)")
        TransientMessageOverlay.shared.show(title: "\(appName) is not responding", body: "")
        return true
    }

    private func focusWindowViaAccessibility(_ window: LauncherWindowItem) {
        // Unminimize if needed (based on last known state when item was constructed)
        if !window.isPlacedInZone {
            _ = AXCall.setAttribute(window.axElement, kAXMinimizedAttribute as CFString, false as CFTypeRef)
        }

        // Make it the main window and raise it
        _ = AXCall.setAttribute(window.axElement, kAXMainAttribute as CFString, true as CFTypeRef)
        _ = AXCall.performAction(window.axElement, kAXRaiseAction as CFString)

        // Activate the application
        if let app = NSRunningApplication(processIdentifier: window.pid) {
            app.activate()
        }

        Logger.debug("Launcher: Focused window via accessibility (not yet managed by Zonogy)")
    }

    /// Places a non-minimized window selected or dragged from a chooser. A drop advances
    /// targeting as if the user had targeted the destination before filling it.
    internal func placeChosenWindow(
        _ managed: ManagedWindow,
        into destination: TargetedZoneManager.TargetedDestination,
        isDrop: Bool,
        reason: String
    ) {
        switch destination {
        case .floating:
            // Remember the source before placement clears it. The sync must leave it empty.
            let vacatedTilingZone = managed.zoneDestination?.tiledKey
            windowPlacementManager.placeWindow(
                managed,
                into: destination,
                floatingPlacement: isDrop ? .dropped : .standard,
                reason: reason,
                forceRetargetAfterFill: isDrop
            )
            syncWindowsToZones(recentlyPlacedInFloatingZone: managed.windowId, explicitlyVacatedZone: vacatedTilingZone)
        case .tiled:
            // Let placement update the target before activation. The callback also runs
            // when the chosen window already occupies the zone.
            var didActivateInPlacement = false
            windowPlacementManager.placeWindow(
                managed,
                into: destination,
                reason: reason,
                forceRetargetAfterFill: isDrop,
                afterPlacementAction: {
                    didActivateInPlacement = true
                    self.activateWindow(managed)
                }
            )
            if !didActivateInPlacement {
                // Honor the selection even if the zone disappeared before placement.
                activateWindow(managed)
            }
            // Placement already applied the window's frame, so this sync skips reapplying it once.
            syncWindowsToZones()
        }
    }

    private func activateWindow(_ managed: ManagedWindow) {
        // Record activity immediately for reliable recency tracking (don't rely on AX notification)
        recordActiveWindowForHistory(windowId: managed.windowId, reason: "launcher-activate")
        raiseWindow(managed)
    }

    // MARK: - App Launch

    func launcherController(_ controller: LauncherController, didLaunchApp url: URL) {
        performDefaultLauncherAction(for: url)
    }

    func launcherController(_ controller: LauncherController, didOpenFileOrFolder url: URL) {
        if !NSWorkspace.shared.open(url) {
            Logger.error("Launcher: Failed to open \(private: url.path)")
        }
    }

    func launcherController(_ controller: LauncherController, didRequestNewWindowForApp url: URL) {
        Logger.debug("Launcher: Option-Enter on app row — opening new window for \(url.lastPathComponent)")
        targetedZoneManager.ensureTargetedZone(reason: "launcher-option-enter")
        openNewWindow(forAppURL: url, reason: "launcher-option-enter")
    }

    /// Performs the default Launcher action for an app URL.
    /// - If the app is running with managed windows: selects its preferred window
    ///   (`selectPreferredWindow(ofAppWithBundleIdentifier:activateInPlace:)`).
    /// - If the app is not running or has no managed windows: launches/activates the app.
    ///
    /// This is the shared code path used by both Launcher and DockMenus click interception.
    ///
    /// - Parameters:
    ///   - activateInPlace: If true, windows already in a zone (not minimized) are activated
    ///     without being moved to the targeted zone. Used by DockMenus which doesn't support "moving"
    ///     windows between zones like the Launcher does. A `hasMainWindow` app's main window then
    ///     stays preferred while it is in a zone, since selecting it no longer moves it.
    ///   - dockItemElement: Optional Dock item accessibility element. When provided and the app has
    ///     no managed windows, we simulate a press on the Dock item instead of using NSWorkspace,
    ///     which triggers the app's native "clicked in Dock" behavior (typically creating a new window).
    internal func performDefaultLauncherAction(for url: URL, activateInPlace: Bool = false, dockItemElement: AXUIElement? = nil) {
        if let bundleId = ApplicationIdentity.bundleIdentifier(forApplicationURL: url),
           selectPreferredWindow(ofAppWithBundleIdentifier: bundleId, activateInPlace: activateInPlace) {
            return
        }

        // No managed windows (app may be running or not): simulate Dock item press if element available
        // This triggers the app's native "clicked in Dock" behavior (launches app or creates new window)
        if let dockItemElement {
            Logger.debug("Launcher: No managed windows, simulating Dock item press for \(url.lastPathComponent)")
            let awaitedBundleId = awaitFirstWindow(ofLaunchAt: url)
            if AXCall.performAction(dockItemElement, kAXPressAction as CFString) != .success {
                endLaunchWait(awaitedBundleId)
            }
            return
        }

        // Normal app launch (not running, or no eligible windows and no Dock element)
        launchApplication(at: url, logPrefix: "Launcher")
    }

    /// Selects the preferred managed window of a running app (respecting hasMainWindow) with
    /// `selectManagedWindow`. Returns false when the app is not running or has no managed windows.
    /// `activateInPlace` is as for `performDefaultLauncherAction`.
    @discardableResult
    internal func selectPreferredWindow(ofAppWithBundleIdentifier bundleId: String, activateInPlace: Bool) -> Bool {
        guard let preferredWindow = preferredManagedWindowForRunningApp(
            bundleIdentifier: bundleId,
            placedMainWindowYields: !activateInPlace
        ) else {
            return false
        }
        selectManagedWindow(preferredWindow, activateInPlace: activateInPlace)
        return true
    }

    // MARK: - App Activation (without changing window placement)

    func launcherController(_ controller: LauncherController, didActivateApp bundleIdentifier: String) {
        guard let app = ApplicationIdentity.runningApplication(bundleIdentifier: bundleIdentifier) else {
            Logger.debug("Launcher: Cannot find running app with bundle ID \(bundleIdentifier)")
            return
        }

        app.activate()
        Logger.debug("Launcher: Activated app \(bundleIdentifier)")
    }

    // MARK: - Zone Removal

    func launcherControllerDidRequestRemoveZone(_ controller: LauncherController) {
        guard let key = targetedZoneKey else { return }
        if let context = screenContexts[key.screenId],
           context.zoneController.allZones.count > 1 {
            Logger.debug("Launcher: Removing targeted zone \(key.index) on screen \(screenContextStore.loggingIndex(for: key.screenId))")
            _ = performRemoveZone(at: key.index, on: key.screenId, announce: false)
        } else {
            Logger.debug("Launcher: Only 1 zone, hiding Launcher")
            launcherController.hide()
        }
    }

    // MARK: - Dismissal

    func launcherControllerDidCancel(_ controller: LauncherController) {
        Logger.debug("Launcher: Cancelled")
        restoreLauncherOriginalTargetIfNeeded(reason: "launcher-cancelled")
        // Implicit again. Cancelling need not come with a focus change, so re-resolve the frontmost
        // window to let an implicit floating target follow its display; deferred because a
        // cancelled row drag arrives here inside an event-tap callback, which must stay cheap.
        targetedZoneManager.markFloatingTargetImplicit(reason: "launcher-cancelled")
        DispatchQueue.main.async { [weak self] in
            guard let self, self.implicitlyTargetedFloatingScreenId != nil else { return }
            self.runFocusedWindowCheck()
        }
    }

    func launcherControllerDidHideForDrag(_ controller: LauncherController) {
        // The Launcher window is gone (isActive is already false) even though the session
        // lives on until the drag ends; release the search pill highlight now.
        refreshIndicators()
    }

    func launcherControllerDidDismiss(_ controller: LauncherController) {
        launcherRetargetSession = nil
        // Release the search pill highlight on the anchor zone's placeholder.
        refreshIndicators()
        Logger.debug("Launcher: Dismissed")
    }

    internal func dismissLauncherIfActive() {
        guard launcherController.isActive else { return }
        launcherController.hide()
    }

    // MARK: - Zone Frame

    func targetedZoneFrame() -> (CGRect, ScreenDescriptor)? {
        // If targeting a tiled zone, return its frame
        if case .tiled(let targetedKey) = targetedZoneManager.targetedDestination,
           let context = screenContexts[targetedKey.screenId],
           let zone = context.zoneController.zone(at: targetedKey.index) {
            let frame = frameWithMargin(for: zone, in: context.zoneController)
            return (frame, context.descriptor)
        }

        return nil
    }

    func targetedScreenId() -> CGDirectDisplayID? {
        targetedZoneManager.targetedDestination?.screenId ?? activeScreenId()
    }

    func menuBarOwnerPid() -> pid_t? {
        // The nonactivatingPanel Launcher doesn't trigger app activation,
        // so lastActiveApplicationPid remains the menu bar owner.
        // If Zonogy itself is frontmost, there is no external menu bar owner to target.
        guard let pid = lastActiveApplicationPid,
              pid != getpid() else {
            return nil
        }
        return pid
    }

    func launcherCurrentCursorAccessibilityPoint() -> CGPoint? {
        currentCursorAccessibilityPoint()
    }

    var launcherWindowProvider: LauncherWindowProvider {
        return self
    }
}
