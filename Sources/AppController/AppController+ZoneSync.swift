import AppKit
import OSLog

/// Synchronizes windows, placeholders, and targeting with the zone layout.
extension AppController {
    private enum ZoneSyncMode {
        case full
        case liveResize(screenId: CGDirectDisplayID)

        var isLiveResize: Bool {
            switch self {
            case .full:
                return false
            case .liveResize:
                return true
            }
        }

        func debugLabel(in appController: AppController) -> String {
            switch self {
            case .full:
                return "full"
            case .liveResize(let screenId):
                return "live-resize screen \(appController.screenContextStore.logDescription(for: screenId))"
            }
        }
    }

    /// Reconcile the layout with live windows and update their frames and placeholders.
    /// A window just moved to a floating zone is exempt from promotion, as is the zone it
    /// explicitly vacated. Callers must request either exception outside a running sync.
    /// A request made mid-pass protects only the follow-up pass.
    internal func syncWindowsToZones(
        recentlyPlacedInFloatingZone: Int? = nil,
        explicitlyVacatedZone: ZoneKey? = nil
    ) {
        runZoneSync(
            mode: .full,
            recentlyPlacedInFloatingZone: recentlyPlacedInFloatingZone,
            explicitlyVacatedZones: explicitlyVacatedZone.map { [$0] } ?? []
        )
    }

    func requestSync() {
        syncWindowsToZones()
    }

    /// Fast sync path for live zone-resize dragging.
    /// Assumes occupancy/topology are stable and focuses on applying updated geometry.
    internal func syncWindowsToZonesForLiveResize(screenId: CGDirectDisplayID) {
        runZoneSync(
            mode: .liveResize(screenId: screenId),
            recentlyPlacedInFloatingZone: nil,
            explicitlyVacatedZones: []
        )
    }

    private func runZoneSync(
        mode: ZoneSyncMode,
        recentlyPlacedInFloatingZone: Int?,
        explicitlyVacatedZones: Set<ZoneKey> = []
    ) {
        // Combine requests made during a sync into one follow-up pass.
        if isSyncingWindows {
            pendingSync = true
            if let recentlyPlacedInFloatingZone {
                pendingSyncRecentlyPlacedInFloatingZone = recentlyPlacedInFloatingZone
            }
            pendingSyncExplicitlyVacatedZones.formUnion(explicitlyVacatedZones)
            return
        }

        // Take all pending skips at the start of a full pass so each placement skips
        // at most one redundant frame update.
        let skipGeometryWindowIds = mode.isLiveResize ? [] : takePendingGeometrySkips()
        isSyncingWindows = true
        defer {
            isSyncingWindows = false
            runPendingZoneSyncIfNeeded()
        }

        let signpostState = ZonogySignposts.pointsOfInterest.beginInterval(
            "ZoneSync",
            "mode=\(mode.debugLabel(in: self), privacy: .public) floatingExclusion=\(recentlyPlacedInFloatingZone ?? -1)"
        )
        defer {
            ZonogySignposts.pointsOfInterest.endInterval("ZoneSync", signpostState)
        }

        Logger.debug("Syncing windows to zones (\(mode.debugLabel(in: self)))")

        if !mode.isLiveResize {
            // Phase 1: Prune destroyed windows from the registry and their zones.
            pruneDestroyedWindowsForSync()

            // Phase 2: Clear any remaining stale occupants and vacate minimized windows' zones.
            clearStaleZoneOccupants()
            vacateZonesOfMinimizedOccupants()
        }

        // Phase 3: Position tiled windows. During a resize drag, update only the affected display.
        let assignedWindowIds = syncTiledWindows(mode: mode, skippingGeometryFor: skipGeometryWindowIds)

        // Phase 4: Match placeholders to empty zones.
        syncPlaceholders(mode: mode)
        logZoneSync(mode: mode, assignedCount: assignedWindowIds.count)

        switch mode {
        case .liveResize(let screenId):
            // Live resize skips to Phase 7 on the display being resized.
            refreshZoneIndicators(forScreens: [screenId])
            // Refresh on every drag update so the target border doesn't trail the window.
            refreshOccupiedZoneTargetBorder()
            if launcherController.isActive, targetedScreenId() == screenId {
                launcherController.repositionIfNeeded()
            }
        case .full:
            // Phase 5: Clear assignments for windows that no longer occupy any zone.
            clearStaleWindowAssignments(except: assignedWindowIds)

            // Phase 6: Promote eligible floating windows into newly emptied tiling zones.
            promoteIntoNewlyEmptiedZones(
                excluding: recentlyPlacedInFloatingZone,
                explicitlyVacatedZones: explicitlyVacatedZones
            )

            // Phase 7: Update targeting and indicators for the final layout.
            refreshAfterZoneSync()
            evaluateWinShotAutoSave()
        }
    }

    private func runPendingZoneSyncIfNeeded() {
        guard pendingSync else { return }
        pendingSync = false
        let pendingFloatingZoneExclusion = pendingSyncRecentlyPlacedInFloatingZone
        pendingSyncRecentlyPlacedInFloatingZone = nil
        let pendingVacatedZones = pendingSyncExplicitlyVacatedZones
        pendingSyncExplicitlyVacatedZones.removeAll()
        let nextMode = nextCoalescedZoneSyncMode(
            pendingFloatingZoneExclusion: pendingFloatingZoneExclusion,
            pendingVacatedZones: pendingVacatedZones
        )
        runZoneSync(
            mode: nextMode,
            recentlyPlacedInFloatingZone: pendingFloatingZoneExclusion,
            explicitlyVacatedZones: pendingVacatedZones
        )
    }

    private func nextCoalescedZoneSyncMode(
        pendingFloatingZoneExclusion: Int?,
        pendingVacatedZones: Set<ZoneKey>
    ) -> ZoneSyncMode {
        // Any pending promotion exception needs a full pass; a live-resize pass would consume
        // the request without processing promotion suppression.
        if pendingFloatingZoneExclusion != nil || !pendingVacatedZones.isEmpty {
            return .full
        }
        if zoneResizeDragInProgress, let dragScreenId = zoneResizeDragScreenId {
            return .liveResize(screenId: dragScreenId)
        }
        return .full
    }

    func markWindowForNextSyncGeometrySkip(windowId: Int) {
        pendingSyncSkipGeometryWindowIds.insert(windowId)
        schedulePendingSyncGeometrySkipCleanupIfNeeded()
    }

    /// Geometry-skip marks are intended for the placement operation's immediate follow-up sync.
    /// If no such sync runs before the next runloop turn, clear the marks to avoid
    /// unrelated later syncs accidentally consuming stale skip state.
    private func schedulePendingSyncGeometrySkipCleanupIfNeeded() {
        guard pendingSyncSkipGeometryCleanupWorkItem == nil else {
            return
        }
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingSyncSkipGeometryCleanupWorkItem = nil
            self.pendingSyncSkipGeometryWindowIds.removeAll()
        }
        pendingSyncSkipGeometryCleanupWorkItem = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    private func takePendingGeometrySkips() -> Set<Int> {
        pendingSyncSkipGeometryCleanupWorkItem?.cancel()
        pendingSyncSkipGeometryCleanupWorkItem = nil
        defer { pendingSyncSkipGeometryWindowIds.removeAll() }
        return pendingSyncSkipGeometryWindowIds
    }

    // MARK: - Zone occupancy

    private func pruneDestroyedWindowsForSync() {
        handleDestroyedWindows(
            windowController.pruneDestroyedExternalWindows(),
            reason: "sync-prune-destroyed",
            retarget: true,
            shouldSync: false
        )
    }

    private func tiledZoneOccupancy() -> [ZoneOccupancyReconciler.ZoneOccupantSnapshot] {
        var snapshots: [ZoneOccupancyReconciler.ZoneOccupantSnapshot] = []
        for screenId in screenOrder {
            guard let context = screenContexts[screenId] else { continue }
            for zone in context.zoneController.allZones {
                snapshots.append(.init(
                    key: ZoneKey(screenId: screenId, index: zone.index),
                    occupantWindowId: zone.occupantWindowId
                ))
            }
        }
        return snapshots
    }

    /// Recapture can leave a zone referring to a window that has already been pruned.
    private func clearStaleZoneOccupants() {
        let liveWindowIds = Set(windowController.allWindows.map { $0.windowId })
        let staleOccupants = ZoneOccupancyReconciler.staleOccupants(
            from: tiledZoneOccupancy(),
            liveWindowIds: liveWindowIds
        )
        var firstClearedZoneKey: ZoneKey?
        for stale in staleOccupants {
            guard let context = screenContexts[stale.key.screenId],
                  let zone = context.zoneController.zone(at: stale.key.index),
                  zone.occupantWindowId == stale.windowId else {
                continue
            }
            Logger.debug(
                "Sync clearing stale zone occupant \(stale.windowId) from zone \(stale.key.index) " +
                "on \(context.descriptor.localizedName) [screen \(screenContextStore.loggingIndex(for: stale.key.screenId))]"
            )
            context.zoneController.removeWindow(windowId: stale.windowId)
            if firstClearedZoneKey == nil {
                firstClearedZoneKey = stale.key
            }
        }
        if let firstClearedZoneKey {
            targetedZoneManager.setTargetedZone(firstClearedZoneKey, reason: "sync-cleared-stale-occupant")
            autoShowLauncherIfEmptyTargetedTiledZone()
        }
    }

    /// Vacates every zone, tiled or floating, whose occupant is minimized. The window's minimize
    /// notification normally takes it out of its zone, but Zonogy ignores that notification for
    /// its own minimizes (whose flows do the cleanup themselves) and drops it during sleep/wake
    /// protection, so a missed cleanup would otherwise leave the zone looking occupied. Unlike the
    /// notification, this does not retarget: the stale zone may belong to a window already on its
    /// way elsewhere, such as one the Launcher is unminimizing into the targeted zone. Only
    /// occupants that WindowServer lists as off screen for no reason Zonogy knows of get an AX
    /// read, so a pass normally makes no AX calls here.
    private func vacateZonesOfMinimizedOccupants() {
        // AX is unreliable while protection is active; the syncs after wake catch up.
        guard !sleepWakeProtectionActive else { return }

        var candidates: [(window: ManagedWindow, screenId: CGDirectDisplayID, zoneIndex: Int?)] = []
        // A display showing a full-screen Space takes its zone windows off screen.
        for screenId in screenOrder where !isScreenPausedForFullScreen(screenId) {
            guard let context = screenContexts[screenId] else {
                continue
            }
            var occupants: [(windowId: Int, zoneIndex: Int?)] = context.zoneController.allZones.compactMap { zone in
                zone.occupantWindowId.map { ($0, zone.index) }
            }
            if let floatingOccupantId = floatingZoneCoordinator.occupants[screenId] {
                occupants.append((floatingOccupantId, nil))
            }
            for occupant in occupants {
                // A window Zonogy unminimizes itself (WinShot restore, floating-drag revert) is
                // booked before it reappears, with its unminimize notification suppressed.
                guard !hasPendingSuppression(windowId: occupant.windowId, event: .deminiaturized),
                      let window = windowController.window(withId: occupant.windowId) else {
                    continue
                }
                candidates.append((window, screenId, occupant.zoneIndex))
            }
        }
        guard !candidates.isEmpty,
              let onScreenWindowNumbers = WindowServerWindowList.onScreenWindowNumbersFrontToBack().map(Set.init) else {
            return
        }

        for (window, screenId, zoneIndex) in candidates
        where !onScreenWindowNumbers.contains(window.backing.cgWindowId) && window.isMinimizedPerAccessibility {
            let bundleId = NSRunningApplication(processIdentifier: window.backing.pid)?.bundleIdentifier ?? "unknown"
            Logger.error(
                "Sync found window \(window.windowId) (\(bundleId), pid \(window.backing.pid), CGWindowID \(window.backing.cgWindowId)) " +
                "minimized in \(zoneIndex.map { "zone \($0)" } ?? "the floating zone") on screen \(screenContextStore.loggingIndex(for: screenId)) " +
                "with its minimize unhandled; vacating the zone"
            )
            clearOnScreenTracking(ofMinimizedWindow: window.windowId)
            removeWindowFromAllZones(windowId: window.windowId, reason: "sync-minimized-occupant", retarget: false)
        }
    }

    private func clearStaleWindowAssignments(except assignedWindowIds: Set<Int>) {
        for window in windowController.allWindows {
            if !assignedWindowIds.contains(window.windowId), !isWindowInFloatingZone(window.windowId) {
                clearManagedWindowZone(window)
            }
        }
    }

    /// Records that `key` was re-occupied outside a sync pass (e.g. a cancelled floating-zone
    /// conversion rebooking its origin), so the zone's next genuine emptying is again detected
    /// as newly empty for floating-occupant promotion.
    internal func noteZoneReoccupiedOutsideSync(_ key: ZoneKey) {
        lastSyncOccupiedZoneKeys.insert(key)
    }

    private func promoteIntoNewlyEmptiedZones(
        excluding windowId: Int?,
        explicitlyVacatedZones: Set<ZoneKey>
    ) {
        let newlyEmptiedZones = ZoneOccupancyReconciler.newlyEmptiedZones(
            from: tiledZoneOccupancy(),
            previouslyOccupied: lastSyncOccupiedZoneKeys,
            explicitlyVacated: explicitlyVacatedZones
        )
        promoteFloatingZoneOccupantsIfNeeded(
            newlyEmptiedZones: newlyEmptiedZones,
            excluding: windowId,
            reason: "sync"
        )

        // A promotion can refill a zone immediately. Record the settled layout for the next pass.
        lastSyncOccupiedZoneKeys = ZoneOccupancyReconciler.occupiedZones(from: tiledZoneOccupancy())
    }

    // MARK: - Window frames

    private func syncTiledWindows(mode: ZoneSyncMode, skippingGeometryFor skipGeometryWindowIds: Set<Int>) -> Set<Int> {
        let screens: [CGDirectDisplayID]
        switch mode {
        case .full:
            screens = screenOrder
        case .liveResize(let screenId):
            screens = [screenId]
        }

        var assignedWindowIds = Set<Int>()
        for screenId in screens {
            guard let context = screenContexts[screenId] else { continue }
            for zone in context.zoneController.allZones {
                guard let windowId = zone.occupantWindowId,
                      let managed = windowController.window(withId: windowId) else {
                    continue
                }
                syncWindowFrame(
                    managed,
                    in: zone,
                    context: context,
                    liveResize: mode.isLiveResize,
                    justPlaced: skipGeometryWindowIds.contains(windowId)
                )
                // Even windows that keep their current frame still belong to their zone.
                setManagedWindow(managed, screenId: screenId, zoneIndex: zone.index)
                assignedWindowIds.insert(windowId)
            }
        }
        if mode.isLiveResize {
            windowController.flushLiveResizeWrites()
        }
        return assignedWindowIds
    }

    private func syncWindowFrame(
        _ managed: ManagedWindow,
        in zone: Zone,
        context: ScreenContext,
        liveResize: Bool,
        justPlaced: Bool
    ) {
        let windowId = managed.windowId
        guard windowId != dragDropCoordinator.currentManualDragWindowId else { return }

        let descriptor = context.descriptor
        let screenId = descriptor.displayId
        if justPlaced {
            Logger.debug(
                "Sync skipping geometry apply for window \(windowId) in zone \(zone.index) " +
                    "on \(context.descriptor.localizedName) [screen \(screenContextStore.loggingIndex(for: screenId))] " +
                    "due to recent placement bookkeeping"
            )
            manualResizeDetachedWindowIds.remove(windowId)
            return
        }
        let zoneKey = ZoneKey(screenId: screenId, index: zone.index)
        if activeFitShouldSkipSync(for: zoneKey, windowId: windowId) {
            Logger.debug("Sync skipping zone \(zone.index) on \(context.descriptor.localizedName) [screen \(screenContextStore.loggingIndex(for: screenId))] due to active ActiveFit window \(windowId)")
            return
        }
        // Focus and layout changes clear the detached flag when a manual resize should snap back.
        guard !manualResizeDetachedWindowIds.contains(windowId) else { return }

        let resolution = stickyResizeFrameResolution(for: managed, zone: zone, controller: context.zoneController)
        if liveResize {
            let previousFrame = liveResizePreviousFrames[windowId]
            let effectiveFrame = windowController.moveWindowForLiveResize(
                managed,
                targetScreenFrame: resolution.frame,
                previousTargetScreenFrame: previousFrame,
                screen: descriptor
            )
            liveResizePreviousFrames[windowId] = effectiveFrame
        } else {
            windowController.moveWindow(managed, to: resolution.frame, on: descriptor)
        }
        if resolution.usesRememberedSize {
            manualResizeDetachedWindowIds.insert(windowId)
        }
    }

    // MARK: - Placeholders and indicators

    private func syncPlaceholders(mode: ZoneSyncMode) {
        let placeholderContextProvider: (CGDirectDisplayID) -> PlaceholderCoordinatorScreenContext? = { screenId in
            guard let context = self.screenContexts[screenId] else {
                return nil
            }
            let zoneController = context.zoneController
            return PlaceholderCoordinatorScreenContext(
                descriptor: context.descriptor,
                zoneController: zoneController,
                displayFrameForZone: { zone in
                    self.frameWithMargin(for: zone, in: zoneController)
                }
            )
        }
        let shouldSuppressPlaceholder: (ZoneKey) -> Bool = { key in
            if self.isScreenPausedForFullScreen(key.screenId) {
                return true
            }
            // UnderCovers suppresses the single-zone placeholder on that screen while active.
            return self.isUnderCoversActive(on: key.screenId) && key.index == 1
        }
        switch mode {
        case .full:
            placeholderCoordinator.syncPlaceholders(
                screenOrder: screenOrder,
                contextProvider: placeholderContextProvider,
                shouldSuppressPlaceholder: shouldSuppressPlaceholder
            )
        case .liveResize(let screenId):
            placeholderCoordinator.syncPlaceholders(
                forScreens: [screenId],
                contextProvider: placeholderContextProvider,
                shouldSuppressPlaceholder: shouldSuppressPlaceholder
            )
        }
    }

    private func refreshAfterZoneSync() {
        targetedZoneManager.ensureTargetedZone(reason: "sync")
        refreshIndicators()
        refreshResizeHandles()
        // Placeholders were just re-fronted, possibly above other windows:
        // recompute where their backgrounds must let clicks pass through.
        schedulePlaceholderPassThroughRefresh(reason: "sync")
        launcherController.repositionIfNeeded()
        // Refresh the Launcher's and CmdTab's zone-derived row data; both are snapshotted
        // at open time and would otherwise stay stale after the optimistic auto-show, or
        // after a minimize/close/restore that lands while the chooser is open.
        launcherController.refreshZoneDerivedDataIfActive()
        cmdTabController.refreshZoneDerivedDataIfActive()
    }

    private func logZoneSync(mode: ZoneSyncMode, assignedCount: Int) {
        let placeholderCount = placeholderCoordinator.activePlaceholderCount

        if mode.isLiveResize {
            Logger.debug(
                "Sync complete (\(mode.debugLabel(in: self))): assigned \(assignedCount) window(s), placeholders \(placeholderCount)"
            )
        } else {
            var occupiedZones = 0
            var emptyZones = 0
            for context in screenContexts.values {
                for zone in context.zoneController.allZones {
                    if zone.isEmpty {
                        emptyZones += 1
                    } else {
                        occupiedZones += 1
                    }
                }
            }
            Logger.debug("Sync complete: assigned \(assignedCount) window(s), placeholders \(placeholderCount), zones: \(occupiedZones) occupied, \(emptyZones) empty")
        }
    }
}
