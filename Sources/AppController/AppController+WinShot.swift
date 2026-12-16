/// WinShot settings, snapshot creation, and chooser actions.
import AppKit

extension AppController {
    // MARK: - Settings

    internal var isWinShotEnabled: Bool {
        WinShotPreferencesStore.loadEnabled()
    }

    internal var winShotAutoSaveMode: WinShotAutoSaveMode {
        WinShotPreferencesStore.loadAutoSaveMode()
    }

    /// True when an explicit pre-clear/pre-switch capture should run (any non-off mode).
    internal var isWinShotPreClearAutoSaveEnabled: Bool {
        isWinShotEnabled && winShotAutoSaveMode != .off
    }

    /// True when arrangements should be auto-saved once they persist for the settle delay.
    internal var isWinShotChangeTrackingEnabled: Bool {
        isWinShotEnabled && winShotAutoSaveMode == .onEveryChange
    }

    internal var winShotMaxSnapshotsStoredInSettings: Int {
        WinShotPreferencesStore.loadMaxSnapshotsStored()
    }

    internal func setWinShotEnabledFromSettings(_ enabled: Bool) {
        Logger.debug("WinShot: settings updated enabled=\(enabled)")
        WinShotPreferencesStore.saveEnabled(enabled)
        // WinShot's shortcuts are registered only while it's on.
        hotkeyService.refreshAfterWinShotToggle()
        // Enabling/disabling WinShot turns arrangement tracking on or off.
        if !enabled {
            winShotManager.endLiveSnapshots()
        }
        evaluateWinShotAutoSave()
    }

    internal func setWinShotAutoSaveModeFromSettings(_ mode: WinShotAutoSaveMode) {
        Logger.debug("WinShot: settings updated autoSaveMode=\(mode.rawValue)")
        WinShotPreferencesStore.saveAutoSaveMode(mode)
        // Time every arrangement afresh, so one that had already settled under the old mode is
        // captured if the new mode calls for it.
        winShotAutoSaveScheduler.reset()
        evaluateWinShotAutoSave()
    }

    internal func setWinShotMaxSnapshotsStoredFromSettings(_ value: Int) {
        let normalized = WinShotPreferencesStore.normalizedMaxSnapshotsStored(value)
        Logger.debug("WinShot: settings updated maxSnapshotsStored=\(normalized)")
        WinShotPreferencesStore.saveMaxSnapshotsStored(normalized)
        winShotManager.enforceConfiguredSnapshotLimit()
        refreshOpenWinShotChooser()
    }

    // MARK: - Snapshot Creation

    /// Save a WinShot snapshot for the active screen (Control-Command-/)
    internal func saveWinShotSnapshot() {
        guard isWinShotEnabled else {
            Logger.debug("WinShot: save shortcut ignored (WinShot disabled)")
            return
        }
        let screenId = activeScreenId()
        createWinShotSnapshot(on: screenId, reason: "user-save")
    }

    /// Auto-save a pre-clear snapshot when the screen currently has managed windows.
    internal func autoSavePreClearWinShotSnapshotIfNeeded(on screenId: CGDirectDisplayID, clearReason: String) {
        guard let context = screenContexts[screenId] else {
            return
        }
        autoSavePreClearWinShotSnapshotIfNeeded(in: context, clearReason: clearReason)
    }

    /// Variant taking the screen context itself, for a display that has just left the screen-context
    /// store (display removal): its zone state is still intact in the removed context.
    internal func autoSavePreClearWinShotSnapshotIfNeeded(in context: ScreenContext, clearReason: String) {
        guard isWinShotPreClearAutoSaveEnabled else {
            return
        }

        let hasManagedWindows =
            context.zoneController.allZones.contains(where: { !$0.isEmpty }) ||
            floatingZoneCoordinator.occupant(on: context.descriptor.displayId) != nil
        guard hasManagedWindows else {
            return
        }

        createWinShotSnapshot(in: context, reason: "clear-zones-\(clearReason)")
    }

    /// Create a WinShot snapshot for the specified screen if eligible.
    /// Pass `refreshChooser: false` for silent background captures (e.g. arrangement-settled) that
    /// should not change the list an already-open chooser shows.
    @discardableResult
    internal func createWinShotSnapshot(
        on screenId: CGDirectDisplayID,
        reason: String,
        refreshChooser: Bool = true
    ) -> WinShotSnapshot? {
        guard let context = screenContexts[screenId] else {
            Logger.debug("WinShot: Cannot create snapshot - no context for \(screenContextStore.logDescription(for: screenId))")
            return nil
        }
        return createWinShotSnapshot(in: context, reason: reason, refreshChooser: refreshChooser)
    }

    /// Create a WinShot snapshot of a screen context's arrangement if eligible (see above).
    @discardableResult
    private func createWinShotSnapshot(
        in context: ScreenContext,
        reason: String,
        refreshChooser: Bool = true
    ) -> WinShotSnapshot? {
        let screenId = context.descriptor.displayId

        // Get floating zone occupant for this screen
        let floatingOccupant = floatingZoneCoordinator.occupant(on: screenId)

        // The floating window's live frame. Unknown for a display that has left the screen-context
        // store (display removal): macOS has already moved its windows elsewhere, so a read now would
        // capture a stray position (restoring then centers the window instead).
        let floatingFrame: CGRect? = {
            guard let floatingOccupant, screenContexts[screenId] != nil else { return nil }
            // A floating occupant currently in full screen is at macOS's frame, not its floating
            // one; with no frame recorded, restoring falls back to its remembered floating size.
            guard !isTrackedFullScreenWindow(floatingOccupant) else { return nil }
            let frame = windowController.actualFrameInScreenCoordinates(for: floatingOccupant, on: context.descriptor)
            // actualFrameInScreenCoordinates returns .zero on AX read failure; treat as no frame.
            return frame == .zero ? nil : frame
        }()

        // Determine active window ID.
        // When a floating zone occupant exists, always mark it as the active window so that
        // restoration brings it to the front (floating zone floats above the tiled layout).
        let activeWindowId = floatingOccupant?.windowId ?? resolveActiveWindowId(on: screenId)

        let snapshot = winShotManager.createSnapshot(
            screenId: screenId,
            zoneController: context.zoneController,
            windowController: windowController,
            screenDescriptor: context.descriptor,
            floatingZoneOccupant: floatingOccupant,
            floatingZoneFrame: floatingFrame,
            windowSizes: arrangedWindowSizes(in: context, floatingOccupant: floatingOccupant),
            rememberedStickyResizeSizesByWindowId: rememberedManualResizeSizesByWindowId,
            activeWindowId: activeWindowId,
            reason: reason
        )

        // Refresh the WinShot chooser if it's open for this screen (skipped for silent captures).
        if snapshot != nil, refreshChooser {
            refreshWinShotChooserIfNeeded(for: screenId)
        }

        return snapshot
    }

    /// Each window's size in a screen context's arrangement, by window id: the size the window
    /// server has for it now. Left out where that is not the window's size in the arrangement: for
    /// every window of a display that has left the screen-context store (macOS has already moved its
    /// windows elsewhere), and for a window in full screen (it is at macOS's frame).
    private func arrangedWindowSizes(in context: ScreenContext, floatingOccupant: ManagedWindow?) -> [Int: CGSize] {
        guard screenContexts[context.descriptor.displayId] != nil else {
            return [:]
        }
        let tiled = context.zoneController.allZones.compactMap {
            $0.occupantWindowId.flatMap(windowController.window(withId:))
        }
        let windows = (tiled + [floatingOccupant].compactMap { $0 }).filter { !isTrackedFullScreenWindow($0) }
        let sizesByCgWindowId = WindowServerWindowList.sizes(of: windows.map { $0.backing.cgWindowId })
        var sizes: [Int: CGSize] = [:]
        for window in windows {
            sizes[window.windowId] = sizesByCgWindowId[window.backing.cgWindowId]
        }
        return sizes
    }

    private func resolveActiveWindowId(on screenId: CGDirectDisplayID) -> Int? {
        let screenDescription = screenContextStore.logDescription(for: screenId)

        if let frontmost = NSWorkspace.shared.frontmostApplication {
            let bundleId = frontmost.bundleIdentifier ?? "unknown"
            Logger.debug(
                "WinShot: Resolving active window id on \(screenDescription) (frontmost pid: \(frontmost.processIdentifier), bundle: \(bundleId))"
            )
        } else {
            Logger.debug("WinShot: Resolving active window id on \(screenDescription) (frontmost: nil)")
        }

        // Prefer the frontmost application's focused managed window.
        if let (managed, pid) = managedWindowForFrontmostApplication(logPrefix: "WinShot activeWindow") {
            let managedScreenId = managed.screenDisplayId ?? detectScreenId(for: managed)
            if let managedScreenId, managedScreenId == screenId {
                Logger.debug("WinShot: Active window resolved to window \(managed.windowId) via frontmost pid \(pid) on \(screenDescription)")
                return managed.windowId
            }

            if let managedScreenId {
                let managedScreenDescription = screenContextStore.logDescription(for: managedScreenId)
                Logger.debug(
                    "WinShot: Frontmost focused window \(managed.windowId) (pid \(pid)) is on \(managedScreenDescription); expected \(screenDescription)"
                )
            } else {
                Logger.debug(
                    "WinShot: Frontmost focused window \(managed.windowId) (pid \(pid)) has no detectable screen; expected \(screenDescription)"
                )
            }
        } else {
            Logger.debug("WinShot: No tracked focused window for frontmost application while resolving active window on \(screenDescription)")
        }

        // Fall back to last active pid.
        guard let lastPid = lastActiveApplicationPid else {
            Logger.debug("WinShot: lastActiveApplicationPid is nil while resolving active window on \(screenDescription)")
            return nil
        }

        if let managed = windowController.focusedWindowIfTracked(pid: lastPid) {
            let managedScreenId = managed.screenDisplayId ?? detectScreenId(for: managed)
            if let managedScreenId, managedScreenId == screenId {
                Logger.debug("WinShot: Active window resolved to window \(managed.windowId) via lastActiveApplicationPid \(lastPid) on \(screenDescription)")
                return managed.windowId
            }

            if let managedScreenId {
                let managedScreenDescription = screenContextStore.logDescription(for: managedScreenId)
                Logger.debug(
                    "WinShot: lastActiveApplicationPid \(lastPid) focused window \(managed.windowId) is on \(managedScreenDescription); expected \(screenDescription)"
                )
            } else {
                Logger.debug(
                    "WinShot: lastActiveApplicationPid \(lastPid) focused window \(managed.windowId) has no detectable screen; expected \(screenDescription)"
                )
            }
        } else {
            Logger.debug("WinShot: lastActiveApplicationPid \(lastPid) has no tracked focused window while resolving active window on \(screenDescription)")
        }

        Logger.debug("WinShot: Active window could not be resolved on \(screenDescription); snapshot activeWindowId will be nil")
        return nil
    }

    internal func currentSnapshotOccupancySignature(on screenId: CGDirectDisplayID) -> WinShotSnapshotOccupancySignature? {
        guard let context = screenContexts[screenId] else {
            return nil
        }

        let zones = context.zoneController.allZones
        var tiledWindowIdsByZoneIndex: [Int: Int] = [:]

        for zone in zones {
            guard let windowId = zone.occupantWindowId,
                  windowController.window(withId: windowId) != nil else {
                continue
            }
            tiledWindowIdsByZoneIndex[zone.index] = windowId
        }

        return WinShotSnapshotOccupancySignature(
            presentZoneIndices: zones.map(\.index),
            tiledWindowIdsByZoneIndex: tiledWindowIdsByZoneIndex,
            floatingZoneWindowId: floatingZoneCoordinator.occupant(on: screenId)?.windowId
        )
    }

    // MARK: - Chooser UI

    /// Show the WinShot chooser for the active screen (Control-Command-Tab)
    internal func showWinShotChooser() {
        guard isWinShotEnabled else {
            Logger.debug("WinShot: chooser shortcut ignored (WinShot disabled)")
            return
        }

        // If the chooser is already active, treat another shortcut press as "next"
        if winShotChooserController.isActive {
            winShotChooserController.cycleNext()
            return
        }

        // A drag in progress (a zone, floating, or unmanaged-window edge drag of a window, or a
        // resize-bar drag) would interleave with a restore on its mouse-up; the chooser waits for the mouse.
        guard !dragDropCoordinator.isDragging, !floatingDragHandler.isActive,
              unmanagedWindowEdgeDragState == nil, !zoneResizeDragInProgress else {
            Logger.debug("WinShot: chooser shortcut ignored (drag in progress)")
            return
        }

        let screenId = activeScreenId()

        // Choosing an arrangement on a display paused for native full-screen exits full-screen first
        // (see AppController+WinShotFullScreenExit.swift). A non-native full-screen pause has nothing
        // to leave, so the chooser does not open there.
        if let pause = fullScreenTracker.fullScreenWindowInfo(for: screenId), !pause.isNativeFullScreen {
            Logger.debug("WinShot: chooser shortcut ignored (\(screenContextStore.logDescription(for: screenId)) paused for non-native full-screen)")
            return
        }

        // With change tracking on, capture the current arrangement now so it's in the chooser from the
        // start. (Background settle captures keep running but don't refresh an already-open chooser.)
        captureWinShotSnapshotForChooserOpenIfNeeded(on: screenId)

        let snapshots = winShotManager.snapshots(for: screenId)

        guard !snapshots.isEmpty else {
            Logger.debug("WinShot: No snapshots available for \(screenContextStore.logDescription(for: screenId))")
            return
        }

        // On a paused display every choice acts — it takes the display out of full screen — so
        // re-offering the newest arrangement is never redundant there: pre-select it (typically
        // the one from before full screen) instead of the usual toggle (nil signature, see policy).
        let currentOccupancySignature = isScreenInOrLeavingFullScreen(screenId)
            ? nil
            : currentSnapshotOccupancySignature(on: screenId)
        let initialSelectedIndex = WinShotChooserInitialSelectionPolicy.initialSelectedIndex(
            snapshotOccupancySignatures: snapshots.map { WinShotSnapshotOccupancySignature(snapshot: $0) },
            currentOccupancySignature: currentOccupancySignature
        )

        winShotChooserController.show(snapshots: snapshots, on: screenId)
        winShotChooserController.selectIndex(initialSelectedIndex)
        winShotChooserController.confirmSelectionIfModifiersReleased()
    }

    /// Refresh the WinShot chooser if it's currently open for the given screen
    internal func refreshWinShotChooserIfNeeded(for screenId: CGDirectDisplayID) {
        guard winShotChooserController.isActive,
              winShotChooserController.currentScreenId == screenId else {
            return
        }

        let snapshots = winShotManager.snapshots(for: screenId)
        winShotChooserController.refreshSnapshots(snapshots)
    }

    /// Refresh the WinShot chooser if it's open on any screen (for changes that can touch any list).
    internal func refreshOpenWinShotChooser() {
        if let chooserScreenId = winShotChooserController.currentScreenId {
            refreshWinShotChooserIfNeeded(for: chooserScreenId)
        }
    }
}

// MARK: - WinShotChooserControllerDelegate

extension AppController: WinShotChooserControllerDelegate {
    func chooserController(_ controller: WinShotChooserController, didSelect snapshotId: UUID, on screenId: CGDirectDisplayID) {
        guard let snapshot = winShotManager.snapshot(withId: snapshotId) else {
            Logger.debug("WinShot: Selected snapshot \(snapshotId) not found")
            return
        }
        // The chooser's display: the snapshot's own, or the neighbor hosting it while its own display
        // is disconnected (see AppController+WinShotDisplayChanges.swift).
        openWinShotSnapshot(snapshot, on: screenId, reason: "winshot-chooser-switch")
    }

    /// Opens a snapshot's arrangement on `screenId` the way the chooser does: the display's current
    /// arrangement gets the same pre-switch auto-save that clear/reset would capture (without any
    /// clear/reset UI behavior), then the snapshot is restored there. A display paused for
    /// full-screen first has to leave it (see AppController+WinShotFullScreenExit.swift).
    internal func openWinShotSnapshot(_ snapshot: WinShotSnapshot, on screenId: CGDirectDisplayID, reason: String) {
        guard !isScreenInOrLeavingFullScreen(screenId) else {
            openWinShotSnapshotAfterExitingFullScreen(snapshot, on: screenId, reason: reason)
            return
        }
        autoSavePreClearWinShotSnapshotIfNeeded(on: screenId, clearReason: reason)
        restoreWinShotSnapshot(snapshot, on: screenId)
    }

    func chooserController(_ controller: WinShotChooserController, didRequestDelete snapshotId: UUID) {
        winShotManager.deleteSnapshot(snapshotId)
        Logger.debug("WinShot: Deleted snapshot \(snapshotId)")

        // Refresh the chooser if still active for the same screen
        if let screenId = controller.currentScreenId {
            refreshWinShotChooserIfNeeded(for: screenId)
        }
    }

    func chooserControllerDidCancel(_ controller: WinShotChooserController) {
        Logger.debug("WinShot: Chooser cancelled")
    }
}
