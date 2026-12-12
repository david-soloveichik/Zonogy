/// Shows placeholders and handles their clicks and external drag feedback.
import AppKit

extension AppController: PlaceholderCoordinatorDelegate, PlaceholderManagerDelegate {
    func placeholderCoordinator(
        _ coordinator: PlaceholderCoordinator,
        prepareToShow placeholder: PlaceholderWindow,
        at frame: CGRect,
        on descriptor: ScreenDescriptor
    ) {
        let screenIndex = screenContextStore.loggingIndex(for: descriptor.displayId)
        Logger.debug("Preparing to show placeholder for zone \(placeholder.zoneIndex) on screen \(screenIndex)")

        Logger.debug("Showing placeholder using show()")
        placeholder.show(at: frame, on: descriptor)
    }

    func placeholderCoordinator(
        _ coordinator: PlaceholderCoordinator,
        prepareToClose placeholder: PlaceholderWindow,
        reason: PlaceholderCoordinator.CloseReason
    ) {
        let screenIndex = screenContextStore.loggingIndex(for: placeholder.screenDisplayId)
        Logger.debug("Preparing to close placeholder for zone \(placeholder.zoneIndex) on screen \(screenIndex) (reason: \(reason))")
        // PlaceholderWindow.close() is called by PlaceholderCoordinator after this callback.
    }

    // MARK: - Placeholder controls

    func placeholderButtonMode(screenId: CGDirectDisplayID, zoneIndex: Int) -> PlaceholderButtonMode {
        placeholderButtonMode(for: screenId, zoneIndex: zoneIndex)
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
            if self.promoteFloatingOccupantIfOverlapping(
                zoneIndex: zoneIndex,
                on: screenId,
                reason: "placeholder-activated-promotion"
            ) {
                self.syncWindowsToZones()
            }
        }
    }

    // MARK: - External drag feedback

    func placeholderExternalDragEntered(screenId: CGDirectDisplayID, zoneIndex: Int) {
        hasObservedRealPlaceholderExternalDragThisGesture = true
        noteExternalDragSourceBundleIdentifierIfNeeded()
        showPlaceholderExternalDragOverlay(for: ZoneKey(screenId: screenId, index: zoneIndex), trigger: "entered")
    }

    func placeholderExternalDragUpdated(screenId: CGDirectDisplayID, zoneIndex: Int) {
        hasObservedRealPlaceholderExternalDragThisGesture = true
        noteExternalDragSourceBundleIdentifierIfNeeded()
        showPlaceholderExternalDragOverlay(for: ZoneKey(screenId: screenId, index: zoneIndex), trigger: "updated")
    }

    func placeholderExternalDragExited(screenId: CGDirectDisplayID, zoneIndex: Int) {
        schedulePlaceholderExternalDragOverlayTearDown(
            from: ZoneKey(screenId: screenId, index: zoneIndex),
            reason: "placeholder-drag-exited"
        )
    }

    func resetObservedPlaceholderExternalDrag(reason: String) {
        guard hasObservedRealPlaceholderExternalDragThisGesture else {
            return
        }
        hasObservedRealPlaceholderExternalDragThisGesture = false
        Logger.debug("Reset placeholder external drag observation (reason: \(reason))")
    }

    func suspendPlaceholderExternalDragOverlay(reason: String) {
        guard placeholderExternalDragOverlayKey != nil else {
            return
        }
        Logger.debug("Suspending placeholder external drag overlay (reason: \(reason))")
        tearDownPlaceholderExternalDragOverlay()
    }

    func resumePlaceholderExternalDragOverlayIfNeeded(cursorPoint: CGPoint?) {
        // The observation flag is set only from the placeholder's own drag tracking, which has
        // already checked the pasteboard content, so this runs at drag-event rate without another
        // pasteboard read.
        guard PlaceholderExternalDragPolicy.shouldResumePlaceholderOverlay(
            gestureModifiersHeld: shouldApplyGestureModifierExternalDrag(),
            isLeftMouseButtonDown: MouseButtons.isLeftMouseButtonDown(),
            hasObservedRealPlaceholderExternalDrag: hasObservedRealPlaceholderExternalDragThisGesture
        ),
              let cursorPoint else {
            return
        }

        // A floating window over the placeholder takes the unmodified drop itself, like a pill.
        let hoveredKey = EdgePillDragPolicy.effectiveZoneHover(
            hoveredZoneKey: resolveEmptyTilingZoneUnderCursor(cursorPoint: cursorPoint),
            hoveredAddZonePill: resolveAddZoneDropTarget(cursorPoint: cursorPoint),
            hoveredFloatingScreenId: resolveFloatingDropTarget(cursorPoint: cursorPoint)
                ?? floatingWindowDropScreenId(containing: cursorPoint)
        )

        guard let key = hoveredKey,
              placeholderCoordinator.hasPlaceholder(for: key),
              !isScreenPausedForFullScreen(key.screenId) else {
            // The drag has left every empty zone (e.g. it is over an occupied zone or an edge
            // pill). Resuming inside a zone's margin ring cancels the placeholder-exit teardown,
            // so without this the overlay would stay highlighted for the rest of the drag.
            if let staleKey = placeholderExternalDragOverlayKey,
               placeholderExternalDragOverlayTeardownWorkItem == nil {
                schedulePlaceholderExternalDragOverlayTearDown(from: staleKey, reason: "drag-left-empty-zones")
            }
            return
        }

        showPlaceholderExternalDragOverlay(for: key, trigger: "resumed")
    }

    private func showPlaceholderExternalDragOverlay(for key: ZoneKey, trigger: String) {
        placeholderExternalDragOverlayTeardownWorkItem?.cancel()
        placeholderExternalDragOverlayTeardownWorkItem = nil

        guard !shouldApplyGestureModifierExternalDrag() else {
            tearDownPlaceholderExternalDragOverlay()
            return
        }
        guard !isScreenPausedForFullScreen(key.screenId) else {
            tearDownPlaceholderExternalDragOverlay()
            return
        }

        let screenIndex = screenContextStore.loggingIndex(for: key.screenId)
        if placeholderExternalDragOverlayKey == nil {
            Logger.debug("Showing placeholder external drag overlay for zone \(key.index) on screen \(screenIndex) (trigger: \(trigger))")
            placeholderExternalDragOverlayManager.present(over: externalDropOverlayDescriptors())
        }
        placeholderExternalDragOverlayKey = key
        placeholderExternalDragOverlayManager.updateHighlight(to: .tiled(key))
    }

    private func schedulePlaceholderExternalDragOverlayTearDown(from key: ZoneKey, reason: String) {
        placeholderExternalDragOverlayTeardownWorkItem?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.placeholderExternalDragOverlayTeardownWorkItem = nil
            let screenIndex = self.screenContextStore.loggingIndex(for: key.screenId)
            Logger.debug("Hiding placeholder external drag overlay for zone \(key.index) on screen \(screenIndex) (reason: \(reason))")
            self.tearDownPlaceholderExternalDragOverlay()
        }

        placeholderExternalDragOverlayTeardownWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: workItem)
    }

    private func tearDownPlaceholderExternalDragOverlay() {
        placeholderExternalDragOverlayTeardownWorkItem?.cancel()
        placeholderExternalDragOverlayTeardownWorkItem = nil
        placeholderExternalDragOverlayManager.tearDown()
        placeholderExternalDragOverlayKey = nil
    }
}
