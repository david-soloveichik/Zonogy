import Foundation

/// Identifies stale occupants and newly emptied tiling zones during synchronization.
enum ZoneOccupancyReconciler {
    struct ZoneOccupantSnapshot: Equatable {
        let key: ZoneKey
        let occupantWindowId: Int?
    }

    struct StaleOccupant: Equatable {
        let key: ZoneKey
        let windowId: Int
    }

    static func occupiedZones(from snapshots: [ZoneOccupantSnapshot]) -> Set<ZoneKey> {
        Set(snapshots.compactMap { $0.occupantWindowId == nil ? nil : $0.key })
    }

    /// An explicit move to a floating zone leaves its source empty, even across displays.
    /// Checking the current zones also rules out any zone that disappeared altogether.
    static func newlyEmptiedZones(
        from snapshots: [ZoneOccupantSnapshot],
        previouslyOccupied: Set<ZoneKey>,
        explicitlyVacated: Set<ZoneKey>
    ) -> Set<ZoneKey> {
        let empty = snapshots.compactMap { $0.occupantWindowId == nil ? $0.key : nil }
        return previouslyOccupied.intersection(empty).subtracting(explicitlyVacated)
    }

    static func staleOccupants(
        from snapshots: [ZoneOccupantSnapshot],
        liveWindowIds: Set<Int>
    ) -> [StaleOccupant] {
        snapshots.compactMap { snapshot in
            guard let occupantId = snapshot.occupantWindowId,
                  !liveWindowIds.contains(occupantId) else {
                return nil
            }
            return StaleOccupant(key: snapshot.key, windowId: occupantId)
        }
    }
}
