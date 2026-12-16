/// Manages per-screen WinShot snapshot storage and lifecycle
import AppKit
import OSLog

final class WinShotManager {
    /// Each display's snapshots, newest-first, keyed by the display whose chooser lists them. That is
    /// the display a snapshot was captured on (`WinShotSnapshot.screenId`) except while that display is
    /// disconnected, when its snapshots are hosted on a neighboring display's list instead.
    private var snapshots: [CGDirectDisplayID: [WinShotSnapshot]] = [:]

    /// Invoked on the main queue with a stored snapshot whose thumbnail has just been redrawn from
    /// newly captured window images, so an open chooser can show it.
    var onThumbnailReady: ((WinShotSnapshot) -> Void)?

    /// Snapshots whose windows are being captured right now. A snapshot has at most one capture in
    /// flight: a request made meanwhile is served by it (see `captureWindowImages`).
    private var windowImageCapturesInFlight: Set<UUID> = []

    // MARK: - Snapshot Access

    /// Get all snapshots for a screen, ordered by creation time (newest first)
    func snapshots(for screenId: CGDirectDisplayID) -> [WinShotSnapshot] {
        return snapshots[screenId] ?? []
    }

    /// Find a snapshot by its unique ID
    func snapshot(withId id: UUID) -> WinShotSnapshot? {
        guard let location = locate(id) else { return nil }
        return snapshots[location.screenId]?[location.index]
    }

    // MARK: - Snapshot Creation

    /// Creates a snapshot for the given screen if eligible. `floatingZoneFrame` is the floating
    /// occupant's current frame in screen coordinates, or nil when unknown (restoring then centers it).
    /// `windowSizes` holds each window's current size where that is its size in the arrangement
    /// (see `WinShotSnapshot.windowSizes`).
    /// Returns the created snapshot, or nil if creation failed or was skipped
    func createSnapshot(
        screenId: CGDirectDisplayID,
        zoneController: ZoneController,
        windowController: WindowController,
        screenDescriptor: ScreenDescriptor,
        floatingZoneOccupant: ManagedWindow?,
        floatingZoneFrame: CGRect?,
        windowSizes: [Int: CGSize],
        rememberedStickyResizeSizesByWindowId: [Int: CGSize],
        activeWindowId: Int?,
        reason: String
    ) -> WinShotSnapshot? {
        // Collect zone data
        let zones = zoneController.allZones

        var zoneFrames: [Int: CGRect] = [:]
        var zoneAssignments: [Int: WindowIdentity] = [:]

        for zone in zones {
            zoneFrames[zone.index] = zone.frame

            if let windowId = zone.occupantWindowId,
               let managed = windowController.window(withId: windowId) {
                zoneAssignments[zone.index] = WindowIdentity.make(from: managed)
            }
        }

        let floatingIdentity = floatingZoneOccupant.map { WindowIdentity.make(from: $0) }

        // Check eligibility: must have at least one non-placeholder window
        let hasWindows = !zoneAssignments.isEmpty || floatingIdentity != nil
        guard hasWindows else {
            Logger.debug("WinShot: Skipping snapshot - no windows on \(ScreenContextStore.logDescription(for: screenId))")
            return nil
        }

        // Occupancy signature (zone assignments + present empty zones): the arrangement's identity.
        let occupancySignature = WinShotSnapshotOccupancySignature(
            presentZoneIndices: zoneFrames.keys,
            tiledWindowIdsByZoneIndex: zoneAssignments.mapValues { $0.windowId },
            floatingZoneWindowId: floatingIdentity?.windowId
        )

        // If a *different* arrangement was live in this screen's list until now, it has just been
        // superseded. (Normally it was already left when the arrangement changed; this covers a
        // capture that comes before that change is noticed.)
        leaveLiveSnapshot(on: screenId, unlessMatching: occupancySignature, windowController: windowController)

        // A capture of an arrangement that already has a snapshot replaces it. The new snapshot keeps
        // the old one's id, so identity stays stable across refreshes — e.g. a silent background
        // re-capture won't invalidate an ID an open chooser is currently displaying — and the images
        // it has of its windows, which show until newer ones arrive. A window whose size is unknown
        // now (see `WinShotSnapshot.windowSizes`) keeps the size it had in the arrangement.
        let replaced = removeSnapshot(matching: occupancySignature, on: screenId)
        if let replaced {
            Logger.debug("WinShot: Replacing existing snapshot \(replaced.id) with same occupancy signature")
        }

        let rememberedTiledWindowSizesByZoneIndex = WinShotStickyResizeSnapshotMapping.snapshotSizesByZoneIndex(
            zoneAssignments: zoneAssignments,
            rememberedSizesByWindowId: rememberedStickyResizeSizesByWindowId
        )

        let snapshot = WinShotSnapshot(
            id: replaced?.id ?? UUID(),
            screenId: screenId,
            createdAt: Date(),
            supersededAt: nil,
            layoutBounds: zoneController.layoutBounds,
            zoneCount: zones.count,
            zoneFrames: zoneFrames,
            rememberedTiledWindowSizesByZoneIndex: rememberedTiledWindowSizesByZoneIndex,
            zoneAssignments: zoneAssignments,
            floatingZoneOccupant: floatingIdentity,
            floatingZoneFrame: floatingZoneFrame,
            activeWindowId: activeWindowId,
            displaySize: screenDescriptor.cocoaBounds.size,
            windowSizes: windowSizes.merging(replaced?.windowSizes ?? [:]) { current, _ in current },
            windowImages: replaced?.windowImages ?? [:],
            thumbnail: replaced?.thumbnail
        )

        // Store snapshot
        addSnapshot(snapshot, for: screenId)

        // Capture the windows now that the snapshot is stored; the thumbnail follows asynchronously.
        captureWindowImages(ofSnapshot: snapshot.id, windowController: windowController)

        ZonogySignposts.pointsOfInterest.emitEvent(
            "WinShotSnapshotCreated",
            "screenId=\(screenId) tiled=\(zoneAssignments.count) floating=\(floatingIdentity != nil ? 1 : 0, privacy: .public) reason=\(reason, privacy: .public)"
        )

        Logger.debug(
            "WinShot: Created snapshot \(snapshot.id) on \(ScreenContextStore.logDescription(for: screenId)) with \(zoneAssignments.count) zone windows + \(floatingIdentity != nil ? 1 : 0) floating (reason: \(reason))"
        )
        snapshot.logDebugDetails(context: "created (reason: \(reason))")

        return snapshot
    }

    // MARK: - On-Screen Life

    /// The display's arrangement is now `signature`. If the snapshot that was live on the display is
    /// of a different arrangement, that arrangement has just left the screen: its on-screen life ends
    /// now, and its windows are captured once more, so its thumbnail shows them as they last looked
    /// there. (The policy finds nothing when the live arrangement's snapshot was removed, e.g. a
    /// window in it closed, or already left.)
    func leaveLiveSnapshot(
        on screenId: CGDirectDisplayID,
        unlessMatching signature: WinShotSnapshotOccupancySignature,
        windowController: WindowController
    ) {
        guard let leftId = WinShotLastActivePolicy.supersededSnapshotId(
            inNewestFirst: snapshots[screenId] ?? [],
            newSignature: signature
        ), let index = snapshots[screenId]?.firstIndex(where: { $0.id == leftId }) else {
            return
        }
        snapshots[screenId]?[index].supersededAt = Date()
        Logger.debug("WinShot: Snapshot \(leftId) left the screen on \(ScreenContextStore.logDescription(for: screenId))")
        captureWindowImages(ofSnapshot: leftId, windowController: windowController)
    }

    /// WinShot was turned off: it follows no arrangement from now, so the on-screen life of every
    /// live snapshot ends here, with no capture. Otherwise a snapshot left live would have its
    /// windows captured later (when WinShot is back on, or its display disconnects) with whatever
    /// they showed while WinShot was off.
    func endLiveSnapshots() {
        let now = Date()
        for (screenId, list) in snapshots {
            for index in list.indices where !list[index].hasBeenSuperseded {
                snapshots[screenId]?[index].supersededAt = now
            }
        }
    }

    /// The display's arrangement has settled on screen without being captured. If a snapshot of it
    /// is stored (it was opened from the chooser, or put together again by hand), that snapshot is
    /// the live one again, as a fresh capture of the arrangement would be.
    func markLive(snapshotMatching signature: WinShotSnapshotOccupancySignature, on screenId: CGDirectDisplayID) {
        // Nothing to do while the list has a live snapshot: it is of this arrangement, since one of
        // another arrangement was left when the display's arrangement changed. (A list holding
        // snapshots merged from a disconnected display can have a second, superseded one of it.)
        guard let list = snapshots[screenId],
              list.first(where: { !$0.hasBeenSuperseded }) == nil,
              let index = list.firstIndex(where: { WinShotSnapshotOccupancySignature(snapshot: $0) == signature }),
              var snapshot = snapshots[screenId]?.remove(at: index) else {
            return
        }
        snapshot.createdAt = Date()
        snapshot.supersededAt = nil
        snapshots[screenId]?.insert(snapshot, at: 0)
        Logger.debug("WinShot: Snapshot \(snapshot.id) is live again on \(ScreenContextStore.logDescription(for: screenId))")
    }

    // MARK: - Snapshot Deletion

    /// Delete a snapshot by its ID
    func deleteSnapshot(_ id: UUID) {
        guard let location = locate(id) else { return }
        snapshots[location.screenId]?.remove(at: location.index)
        Logger.debug("WinShot: Deleted snapshot \(id) from \(ScreenContextStore.logDescription(for: location.screenId))")
    }

    /// Remove all snapshots containing a specific window ID
    /// Called when a window is closed
    func removeSnapshotsContaining(windowId: Int) {
        var removedCount = 0
        for screenId in snapshots.keys {
            let before = snapshots[screenId]?.count ?? 0
            snapshots[screenId]?.removeAll { $0.contains(windowId: windowId) }
            let after = snapshots[screenId]?.count ?? 0
            removedCount += (before - after)
        }

        if removedCount > 0 {
            Logger.debug("WinShot: Removed \(removedCount) snapshot(s) containing window \(windowId)")
        }
    }

    /// Remove all snapshots containing a window matching the given identity
    func removeSnapshotsContaining(identity: WindowIdentity) {
        removeSnapshotsContaining(windowId: identity.windowId)
    }

    /// Clear all snapshots
    func clearAllSnapshots() {
        let totalCount = snapshots.values.reduce(0) { $0 + $1.count }
        snapshots.removeAll()
        if totalCount > 0 {
            Logger.debug("WinShot: Cleared all \(totalCount) snapshot(s)")
        }
    }

    /// Enforces the configured per-screen snapshot limit immediately across all screens.
    func enforceConfiguredSnapshotLimit() {
        let maxPerScreen = WinShotPreferencesStore.loadMaxSnapshotsStored()
        for screenId in snapshots.keys {
            trimSnapshotsIfNeeded(for: screenId, maxPerScreen: maxPerScreen)
        }
    }

    // MARK: - Display Disconnect / Reconnect

    /// A display was disconnected at `disconnectedAt`, ending the on-screen life of its live
    /// arrangement, whose windows are captured once more as for any arrangement leaving the screen.
    /// Its snapshots move onto `hostScreenId`, whose chooser shows them alongside the host's own
    /// (opening there, fitted) until the display returns; the host's limit applies to the merged
    /// list right away, so the oldest snapshots of either display may be dropped. With no host (no
    /// display remains) they stay put for the display's return.
    func handleScreenDisconnected(
        _ removedScreenId: CGDirectDisplayID,
        hostScreenId: CGDirectDisplayID?,
        at disconnectedAt: Date,
        windowController: WindowController
    ) {
        let removedCount = snapshots[removedScreenId]?.count ?? 0
        guard removedCount > 0 else { return }
        let liveSnapshotId = snapshots[removedScreenId]?.first(where: { !$0.hasBeenSuperseded })?.id
        snapshots = WinShotDisplayMergePolicy.lists(
            afterDisconnecting: removedScreenId,
            into: hostScreenId,
            disconnectedAt: disconnectedAt,
            from: snapshots
        )
        if let liveSnapshotId {
            captureWindowImages(ofSnapshot: liveSnapshotId, windowController: windowController)
        }
        guard let hostScreenId else {
            Logger.debug("WinShot: No display remains to host the \(removedCount) snapshot(s) of removed \(ScreenContextStore.logDescription(for: removedScreenId))")
            return
        }
        trimSnapshotsIfNeeded(for: hostScreenId, maxPerScreen: WinShotPreferencesStore.loadMaxSnapshotsStored())
        Logger.debug(
            "WinShot: Merged \(removedCount) snapshot(s) of removed \(ScreenContextStore.logDescription(for: removedScreenId)) onto \(ScreenContextStore.logDescription(for: hostScreenId))"
        )
    }

    /// A display was connected: every surviving snapshot captured on it returns from wherever it was
    /// merged, so the display's chooser lists its own snapshots again.
    func handleScreenConnected(_ screenId: CGDirectDisplayID) {
        let countBefore = snapshots[screenId]?.count ?? 0
        snapshots = WinShotDisplayMergePolicy.lists(afterConnecting: screenId, from: snapshots)
        let returnedCount = (snapshots[screenId]?.count ?? 0) - countBefore
        guard returnedCount > 0 else { return }
        trimSnapshotsIfNeeded(for: screenId, maxPerScreen: WinShotPreferencesStore.loadMaxSnapshotsStored())
        Logger.debug(
            "WinShot: Returned \(returnedCount) snapshot(s) to reconnected \(ScreenContextStore.logDescription(for: screenId))"
        )
    }

    // MARK: - Private Helpers

    /// Where a snapshot is stored, by id — on whichever display's list currently hosts it.
    private func locate(_ id: UUID) -> (screenId: CGDirectDisplayID, index: Int)? {
        for (screenId, screenSnapshots) in snapshots {
            if let index = screenSnapshots.firstIndex(where: { $0.id == id }) {
                return (screenId, index)
            }
        }
        return nil
    }

    private func addSnapshot(_ snapshot: WinShotSnapshot, for screenId: CGDirectDisplayID) {
        if snapshots[screenId] == nil {
            snapshots[screenId] = []
        }

        // Insert at the beginning (newest first)
        snapshots[screenId]?.insert(snapshot, at: 0)

        let maxPerScreen = WinShotPreferencesStore.loadMaxSnapshotsStored()
        trimSnapshotsIfNeeded(for: screenId, maxPerScreen: maxPerScreen)
    }

    private func trimSnapshotsIfNeeded(for screenId: CGDirectDisplayID, maxPerScreen: Int) {
        guard snapshots[screenId] != nil else {
            return
        }

        while let count = snapshots[screenId]?.count, count > maxPerScreen {
            let removed = snapshots[screenId]?.removeLast()
            Logger.debug(
                "WinShot: Removed oldest snapshot \(removed?.id.uuidString ?? "unknown") to stay within limit \(maxPerScreen)"
            )
        }
    }

    /// Take the snapshot of the arrangement `signature` out of a display's list, if it has one.
    private func removeSnapshot(
        matching signature: WinShotSnapshotOccupancySignature,
        on screenId: CGDirectDisplayID
    ) -> WinShotSnapshot? {
        guard let index = snapshots[screenId]?.firstIndex(where: {
            WinShotSnapshotOccupancySignature(snapshot: $0) == signature
        }) else {
            return nil
        }
        return snapshots[screenId]?.remove(at: index)
    }

    /// Capture a stored snapshot's windows afresh, take the images that show them as arranged (see
    /// `WinShotWindowImagePolicy`), and redraw its thumbnail.
    ///
    /// While a capture of the snapshot is in flight, another request joins it instead of starting
    /// one: its images are at most moments old. This matters when a chooser switch follows the
    /// chooser opening closely: the images requested at the opening, before the switch moved any
    /// window, are the ones kept. The snapshot is found by id when the images land, since it may have
    /// been replaced by a newer capture of the same arrangement or moved to another display's list
    /// meanwhile (a display-removal capture is merged onto the neighbor right away).
    private func captureWindowImages(ofSnapshot id: UUID, windowController: WindowController) {
        guard !windowImageCapturesInFlight.contains(id), let snapshot = snapshot(withId: id) else {
            return
        }

        let targets = WinShotThumbnailComposer.tiles(in: snapshot).compactMap { tile in
            windowController.window(withId: tile.windowId).map { window in
                WinShotWindowImageCapture.Target(
                    windowId: tile.windowId,
                    cgWindowId: CGWindowID(window.backing.cgWindowId),
                    tilePixelSize: WinShotThumbnailComposer.pixelSize(of: tile, in: snapshot),
                    arrangedSize: snapshot.windowSizes[tile.windowId]
                )
            }
        }

        windowImageCapturesInFlight.insert(id)
        let signpostState = ZonogySignposts.pointsOfInterest.beginInterval(
            "WinShotCaptureThumbnail",
            "snapshot=\(id)"
        )

        WinShotWindowImageCapture.capture(targets) { [weak self] images in
            // Delivered on the main queue.
            ZonogySignposts.pointsOfInterest.endInterval("WinShotCaptureThumbnail", signpostState)

            guard let self else {
                return
            }
            self.windowImageCapturesInFlight.remove(id)
            // Nil when the snapshot was trimmed or deleted meanwhile.
            if let snapshot = self.takeWindowImages(images, forSnapshot: id) {
                self.onThumbnailReady?(snapshot)
            }
        }
    }

    /// Give a stored snapshot the captured images that show its windows as arranged, and redraw its
    /// thumbnail. A window captured at another size keeps the image it has (see
    /// `WinShotWindowImagePolicy`). Returns the updated snapshot, or nil if no such snapshot is
    /// currently stored.
    private func takeWindowImages(
        _ images: [Int: WinShotWindowImageCapture.WindowImage],
        forSnapshot id: UUID
    ) -> WinShotSnapshot? {
        guard let location = locate(id),
              var snapshot = snapshots[location.screenId]?[location.index] else {
            return nil
        }

        var takenWindowIds: [Int] = []
        for (windowId, captured) in images {
            let arrangedSize = snapshot.windowSizes[windowId]
            guard WinShotWindowImagePolicy.takes(
                windowSize: captured.windowSize,
                arrangedSize: arrangedSize,
                hasImage: snapshot.windowImages[windowId] != nil
            ) else {
                func describe(_ size: CGSize?) -> String { size.map { "\($0)" } ?? "an unknown size" }
                Logger.debug(
                    "WinShot thumbnail: window \(windowId) captured at \(describe(captured.windowSize)), arranged at \(describe(arrangedSize)); keeping its earlier image"
                )
                continue
            }
            snapshot.windowImages[windowId] = captured.image
            takenWindowIds.append(windowId)
        }
        Logger.debug("WinShot thumbnail: snapshot \(id) took new images of windows \(takenWindowIds.sorted())")
        snapshot.thumbnail = WinShotThumbnailComposer.thumbnail(of: snapshot)

        snapshots[location.screenId]?[location.index] = snapshot
        return snapshot
    }
}
