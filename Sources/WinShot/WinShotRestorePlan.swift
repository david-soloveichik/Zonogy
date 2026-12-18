/// Selects the occupants that fit the destination layout before a restore changes any zones, and
/// the window the restore brings to the front.
import CoreGraphics

struct WinShotRestorePlan {
    let zoneCount: Int
    let tiled: [(zoneIndex: Int, identity: WindowIdentity)]
    let floating: (identity: WindowIdentity, frame: CGRect?)?
    let removedWindowIds: [Int]

    init(snapshot: WinShotSnapshot, maxZoneCount: Int, currentWindowIds: [Int]) {
        // A snapshot from a layout with more zones may lose its last few occupants.
        // Use the same assignments for placement and for deciding which windows stay.
        let count = min(snapshot.zoneCount, maxZoneCount)
        zoneCount = count
        tiled = snapshot.zoneAssignments.compactMap { index, identity in
            index <= count ? (index, identity) : nil
        }
        floating = snapshot.floatingZoneOccupant.map { ($0, snapshot.floatingZoneFrame) }

        var retained = Set(tiled.map { $0.identity.windowId })
        if let floating {
            retained.insert(floating.identity.windowId)
        }
        removedWindowIds = currentWindowIds.filter { !retained.contains($0) }
    }

    /// The window a restore brings to the front: the one that was active at capture if the restore
    /// includes it. Otherwise the floating window (it sits above the tiled layout), or else the most
    /// recently used of the restored tiled windows, so a restore always ends with a window focused.
    /// While tiled windows can cover the floating window (`floatingFirst`), a restored floating window
    /// comes first: a tiled window activated over it could bury it.
    /// - Parameter windowIdsByRecency: window ids, most recently used first.
    static func activeWindowId(
        recorded: Int?,
        restoredTiledWindowIds: [Int],
        restoredFloatingWindowId: Int?,
        floatingFirst: Bool,
        windowIdsByRecency: [Int]
    ) -> Int? {
        if floatingFirst, let restoredFloatingWindowId {
            return restoredFloatingWindowId
        }
        if let recorded, recorded == restoredFloatingWindowId || restoredTiledWindowIds.contains(recorded) {
            return recorded
        }
        if let restoredFloatingWindowId {
            return restoredFloatingWindowId
        }
        return windowIdsByRecency.first(where: restoredTiledWindowIds.contains) ?? restoredTiledWindowIds.first
    }
}
