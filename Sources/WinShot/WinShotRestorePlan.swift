/// Selects the occupants that fit the destination layout before a restore changes any zones.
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
}
