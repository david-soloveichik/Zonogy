/// Restores a WinShot arrangement on the chosen display and returns focus to its active window.
import AppKit

extension AppController {
    /// Restore a WinShot snapshot on `screenId` with parallel window operations. The snapshot's
    /// geometry is first mapped onto the display's current visible bounds (see
    /// `WinShotSnapshot.retargeted`), so an arrangement captured on another display opens scaled to
    /// fit, and one captured on this display reproduces exactly while its visible bounds are unchanged.
    internal func restoreWinShotSnapshot(_ storedSnapshot: WinShotSnapshot, on screenId: CGDirectDisplayID) {
        guard let context = screenContexts[screenId] else {
            Logger.debug("WinShot: Cannot restore - no context for \(screenContextStore.logDescription(for: screenId))")
            return
        }

        let snapshot = storedSnapshot.retargeted(to: screenId, layoutBounds: context.zoneController.layoutBounds)
        // Targeting follows the restore when the target is on this display now, before any zone
        // changes: a zone the restore removes sends the target elsewhere during the sync.
        let retargetsHere = targetedZoneManager.targetedDestination?.screenId == screenId
        beginWinShotRestore(storedSnapshot, on: screenId)
        // Tiled windows leave and rejoin zones below: the tiling layer catches up once, at the end,
        // rather than returning them to the normal layer and lowering them again in between.
        isTilingLayerDeferred = true
        defer {
            isTilingLayerDeferred = false
            reconcileTilingLayer()
        }

        // Step 1: Identify the display's current tiled and floating windows.
        // Step 2: Keep the snapshot assignments that fit the current layout.
        // Step 3: Find the current windows to minimize.
        let plan = WinShotRestorePlan(
            snapshot: snapshot,
            maxZoneCount: context.zoneController.layoutStyle.maxZoneCount,
            currentWindowIds: currentWindowIdsForRestore(on: screenId)
        )
        // Recovery can run before activation, for example right after a full-screen exit: keep it
        // from placing the windows to minimize back into the restored layout. Marked before any zone
        // changes, which can refresh the tiling layer: a removed tile stays lowered until minimized.
        windowsAwaitingRestoreMinimize.formUnion(plan.removedWindowIds)

        // Step 4: Restore the zone configuration.
        restoreZoneConfiguration(snapshot: snapshot, zoneCount: plan.zoneCount, context: context)

        // Step 5: PREP PHASE - Find the windows and detach them from their old zones.
        let windows = prepareRestoreWindows(plan, in: context)
        restoreStickyResizeRememberedSizes(from: snapshot, tiled: windows.tiled)

        // The window to bring to the front. The one active at capture may be missing from the
        // restore (a full-screen window stays in its Space), or none may have been recorded.
        let activeWindowId = WinShotRestorePlan.activeWindowId(
            recorded: snapshot.activeWindowId,
            restoredTiledWindowIds: windows.tiled.map { $0.window.windowId },
            restoredFloatingWindowId: windows.floating?.window.windowId,
            floatingFirst: !keepsTiledWindowsBelow,
            windowIdsByRecency: windowController.allWindowsOrderedByRecency().map(\.windowId)
        )

        // Step 6: UNMINIMIZE PHASE - Start bringing back tiled and floating windows
        // together so the user sees them appear while the rest of the layout is restored.
        unminimizeForRestore(windows, activeWindowId: activeWindowId, on: context.descriptor)

        // Step 6b: Suppress ActiveFit before assignment.
        // Step 7: ASSIGNMENT PHASE - Assign all tiled windows to their zones.
        // Step 8: POSITION PHASE - Move them to their target frames.
        restoreTiledWindows(windows.tiled, in: context)

        // Step 9: REMOVAL PHASE - Vacate replaced windows before sync so empty zones
        // get placeholders. Defer minimization until Step 12.
        let removedWindowIds = plan.removedWindowIds
        for windowId in removedWindowIds {
            removeWindowFromAllZones(windowId: windowId, reason: "winshot-restore", retarget: false)
        }

        // Step 10: Sync and refresh now that tiled occupancy is final.
        syncWindowsToZones()
        refreshIndicators()

        // Step 11: FLOATING ZONE ASSIGNMENT - Assign and position the floating window, without
        // activating it: Step 12 activates the active window, which it may be. Activating it here
        // too would make minimization wait for an extra raise. It is protected only when it is the
        // one to focus, so that protection does not take focus from a tiled one.
        if let (floating, frame) = windows.floating {
            assignWindowToFloatingZone(
                floating,
                on: screenId,
                placement: frame.map { .frame($0) } ?? .standard,
                activate: false,
                reason: "winshot-restore"
            )
            if floating.windowId == activeWindowId {
                scheduleFloatingZoneProtection(windowId: floating.windowId)
            }
        }

        snapshot.logDebugDetails(context: "restoring")

        // Step 12: Restore focus, then minimize the windows removed in Step 9.
        // Minimizing a frontmost app's focused window can bring one of its other windows
        // forward, even on another display.
        activateRestoredWindow(activeWindowId, floatingWindowId: windows.floating?.window.windowId) { [weak self] in
            self?.minimizeRemovedWindows(removedWindowIds)
        }

        // Step 13: Update targeting for the restored layout.
        if retargetsHere {
            retargetAfterWinShotRestore(on: screenId)
        }
        Logger.debug("WinShot: Snapshot restoration complete")
    }

    // MARK: - Restore preparation

    private func beginWinShotRestore(_ storedSnapshot: WinShotSnapshot, on screenId: CGDirectDisplayID) {
        // A restore replaces the zone topology without going through the shared add/remove paths;
        // a pending shortcut-hold follow-up's captured zone would be stale. (Restores can land
        // asynchronously, e.g. a delayed open after a full-screen exit.)
        cancelShortcutHoldFollowUp(reason: "winshot-restore")

        // Restoring a snapshot implies re-entering managed tiling. Ensure UnderCovers is exited so
        // placeholders are not incorrectly suppressed after the restore.
        endUnderCovers(on: screenId, reason: "winshot-restore", recreatePlaceholders: false)

        // Keep the Launcher from taking focus or covering windows during the restore.
        dismissLauncherIfActive()

        // Only the final activation should change window recency.
        scheduleActivityRecordingSuppression(reason: "winshot-restore")

        // Clear any stale pending re-raise from a previous restore whose notifications never arrived.
        pendingRestoreRaise = nil

        let originDescription = storedSnapshot.screenId == screenId
            ? "" : " (captured on \(screenContextStore.logDescription(for: storedSnapshot.screenId)))"
        Logger.debug("WinShot: Restoring snapshot \(storedSnapshot.id) on \(screenContextStore.logDescription(for: screenId))\(originDescription)")
    }

    private func currentWindowIdsForRestore(on screenId: CGDirectDisplayID) -> [Int] {
        var ids: [Int] = []
        if let context = screenContexts[screenId] {
            for zone in context.zoneController.allZones {
                if let id = zone.occupantWindowId, windowController.window(withId: id) != nil {
                    ids.append(id)
                }
            }
        }
        if let floating = floatingZoneCoordinator.occupant(on: screenId) {
            ids.append(floating.windowId)
        }
        return ids
    }

    /// - Parameter zoneCount: the snapshot's zone count already clamped to the active layout's maximum.
    private func restoreZoneConfiguration(snapshot: WinShotSnapshot, zoneCount targetZoneCount: Int, context: ScreenContext) {
        clearRememberedManualResizeSizes(on: snapshot.screenId, reason: "winshot-restore-zone-config")

        let currentZoneCount = context.zoneController.allZones.count

        if currentZoneCount != targetZoneCount {
            context.zoneController.setZoneCount(to: targetZoneCount)
            placeholderCoordinator.clearPlaceholdersForScreen(snapshot.screenId)
        }

        // In the dual-bar layout the same zone count can tile either side; recover the
        // snapshot's column arrangement from its saved frames before restoring ratios.
        context.zoneController.alignSides(toSavedFrames: snapshot.zoneFrames)

        // Restore zone frames/ratios: each saved frame re-derives the ratios the zone participates
        // in (column split, and its side's stack split when stacked).
        for zoneIndex in 1...targetZoneCount {
            if let savedFrame = snapshot.zoneFrames[zoneIndex] {
                context.zoneController.resizeZone(at: zoneIndex, to: savedFrame, allowOccupied: true)
            }
        }
    }

    private struct TiledRestore {
        let window: ManagedWindow
        let zoneIndex: Int
        let frame: CGRect
    }

    private struct RestoreWindows {
        var tiled: [TiledRestore] = []
        var floating: (window: ManagedWindow, frame: CGRect?)?
        var minimized: [(window: ManagedWindow, frame: CGRect?)] = []
    }

    /// Resolve and detach each window before assigning any of them. Record minimized windows
    /// in the order they should reappear, with the floating window last.
    private func prepareRestoreWindows(_ plan: WinShotRestorePlan, in context: ScreenContext) -> RestoreWindows {
        var windows = RestoreWindows()
        for (zoneIndex, identity) in plan.tiled {
            guard let window = restorableWindow(matching: identity) else {
                Logger.debug("WinShot: No window to restore for identity \(identity.windowId) in zone \(zoneIndex)")
                continue
            }
            guard let zone = context.zoneController.zone(at: zoneIndex) else { continue }

            detachForWinShotRestore(window)
            let frame = frameWithMargin(for: zone, in: context.zoneController)
            windows.tiled.append(TiledRestore(window: window, zoneIndex: zoneIndex, frame: frame))
            if window.isMinimizedPerAccessibility {
                windows.minimized.append((window, frame))
            }
        }

        if let floating = plan.floating {
            guard let window = restorableWindow(matching: floating.identity) else {
                Logger.debug("WinShot: No window to restore for floating zone identity \(floating.identity.windowId)")
                return windows
            }
            detachForWinShotRestore(window)
            windows.floating = (window, floating.frame)
            if window.isMinimizedPerAccessibility {
                windows.minimized.append((window, floating.frame))
            }
        }
        return windows
    }

    private func detachForWinShotRestore(_ managed: ManagedWindow) {
        // Remove the window from any zone it's currently in (could be on another screen)
        for (otherScreenId, otherContext) in screenContexts {
            if otherContext.zoneController.zoneForWindow(windowId: managed.windowId) != nil {
                Logger.debug("WinShot: Removing window \(managed.windowId) from zone on \(screenContextStore.logDescription(for: otherScreenId)) before restore")
                otherContext.zoneController.removeWindow(windowId: managed.windowId)
            }
        }

        // Clear from any floating zone
        if isWindowInFloatingZone(managed.windowId) {
            clearFloatingZone(for: managed.windowId, reason: "winshot-restore")
        }
    }

    /// The window a snapshot identity restores: the window with its id, so a restore places exactly
    /// the windows `WinShotRestorePlan` keeps, each once. A window in full screen is left out: macOS
    /// controls a full-screen window's frame, so it stays where it is and its slot opens empty.
    /// (Only a window on another display can be full screen here: a full-screen destination leaves
    /// full screen before the restore opens.)
    private func restorableWindow(matching identity: WindowIdentity) -> ManagedWindow? {
        guard let managed = windowController.window(withId: identity.windowId) else {
            return nil
        }
        guard !isTrackedFullScreenWindow(managed) else {
            Logger.debug("WinShot: Leaving full-screen window \(managed.windowId) out of the restore")
            return nil
        }
        return managed
    }

    /// Restored tiled windows end up with the snapshot's Sticky Resize remembered sizes, or none:
    /// whatever they remembered where they came from (e.g. the display an arrangement was dragged
    /// from) is cleared first. The destination display's own sizes were already cleared along with
    /// its zone geometry.
    private func restoreStickyResizeRememberedSizes(
        from snapshot: WinShotSnapshot,
        tiled: [TiledRestore]
    ) {
        for item in tiled {
            clearRememberedManualResizeSize(for: item.window.windowId, reason: "winshot-restore")
        }

        guard stickyResizeEnabled,
              !snapshot.rememberedTiledWindowSizesByZoneIndex.isEmpty else {
            return
        }

        let restoredWindowIdsByZoneIndex = Dictionary(
            uniqueKeysWithValues: tiled.map { ($0.zoneIndex, $0.window.windowId) }
        )
        let restoredSizes = WinShotStickyResizeSnapshotMapping.restoredSizesByWindowId(
            snapshotSizesByZoneIndex: snapshot.rememberedTiledWindowSizesByZoneIndex,
            restoredWindowIdsByZoneIndex: restoredWindowIdsByZoneIndex
        )
        guard !restoredSizes.isEmpty else {
            return
        }

        for (windowId, size) in restoredSizes {
            rememberedManualResizeSizesByWindowId[windowId] = size
        }

        Logger.debug(
            "WinShot: restored Sticky Resize remembered sizes for windows \(restoredSizes.keys.sorted()) " +
            "from snapshot \(snapshot.id)"
        )
    }

    // MARK: - Placement and activation

    private func unminimizeForRestore(
        _ windows: RestoreWindows,
        activeWindowId: Int?,
        on descriptor: ScreenDescriptor
    ) {
        guard !windows.minimized.isEmpty else { return }

        // Suppress normal placement and arrange to raise the active window again as each
        // other window comes forward. Arm both before requesting any unminimizes.
        let ids = windows.minimized.map { $0.window.windowId }
        suppressNextEvents(for: ids, events: [.deminiaturized], reason: "winshot-restore")
        if let activeWindowId {
            let others = Set(ids).subtracting([activeWindowId])
            if !others.isEmpty {
                pendingRestoreRaise = PendingRestoreRaise(activeWindowId: activeWindowId, pendingWindowIds: others)
            }
        }

        for (window, frame) in windows.minimized {
            unminimizeWithPrePositioning(window, targetFrame: frame, on: descriptor, reason: "winshot-restore")
        }
    }

    private func restoreTiledWindows(_ tiled: [TiledRestore], in context: ScreenContext) {
        guard !tiled.isEmpty else { return }

        // Assignment can trigger ActiveFit. Wait for the layout to settle before revealing.
        scheduleActiveFitSuppression(windowIds: tiled.map { $0.window.windowId })
        for item in tiled {
            // A window displaced just before the restore may still have its minimization queued.
            cancelPendingMinimization(windowId: item.window.windowId)
            context.zoneController.assignWindow(windowId: item.window.windowId, toZoneIndex: item.zoneIndex)
            setManagedWindow(item.window, screenId: context.descriptor.displayId, zoneIndex: item.zoneIndex)
        }
        for item in tiled {
            windowController.moveWindow(item.window, to: item.frame, on: context.descriptor)
        }
    }

    private func activateRestoredWindow(
        _ windowId: Int?,
        floatingWindowId: Int?,
        afterActivation: @escaping () -> Void
    ) {
        guard let windowId, let window = windowController.window(withId: windowId) else {
            afterActivation()
            return
        }
        if windowId == floatingWindowId {
            activateFloatingZoneWindow(window, reason: "winshot-restore", afterActivation: afterActivation)
            return
        }

        recordActiveWindowForHistory(windowId: windowId, reason: "winshot-activate")
        raiseWindow(window, afterActivation: afterActivation)
        if let screenId = window.screenDisplayId ?? detectScreenId(for: window),
           let zoneIndex = window.zoneIndex {
            _ = applyRememberedStickyResizeFrameIfAvailable(
                for: window,
                screenId: screenId,
                zoneIndex: zoneIndex,
                reason: "winshot-restore-activate"
            )
        }
    }

    private func minimizeRemovedWindows(_ windowIds: [Int]) {
        windowsAwaitingRestoreMinimize.subtract(windowIds)
        // A window gone or placed again since its removal stays as it is.
        let windows = windowIds
            .compactMap { windowController.window(withId: $0) }
            .filter { $0.zoneIndex == nil && !$0.isInFloatingZone }
        for window in windows {
            minimizeWindowProgrammatically(window, reason: "winshot-restore")
        }
        // Verify minimization took effect. Some apps like Word seem to sometimes auto-activate
        // sibling windows when one is minimized, which can cancel a rapid-fire minimize.
        for window in windows {
            scheduleMinimizeVerification(windowId: window.windowId, reason: "winshot-restore")
        }
    }

    private func retargetAfterWinShotRestore(on screenId: CGDirectDisplayID) {
        if let emptyZone = targetedZoneManager.lowestIndexEmptyZoneOnSameScreen(screenId: screenId, excluding: nil) {
            targetedZoneManager.setTargetedZone(emptyZone, reason: "winshot-restore")
        } else {
            targetedZoneManager.setFloatingTarget(on: screenId, reason: "winshot-restore")
        }
    }
}
