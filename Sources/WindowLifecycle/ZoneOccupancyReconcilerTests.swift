import Foundation
import CoreGraphics

/// Guardrail tests for stale occupants and floating-window promotion after a zone empties.
enum ZoneOccupancyReconcilerTests {
    static func run() {
        let screen1: CGDirectDisplayID = 1
        let screen2: CGDirectDisplayID = 2

        do {
            let emptied = ZoneKey(screenId: screen1, index: 1)
            let alreadyEmpty = ZoneKey(screenId: screen1, index: 2)
            let removed = ZoneKey(screenId: screen1, index: 3)
            let vacated = ZoneKey(screenId: screen2, index: 1)
            let filled = ZoneKey(screenId: screen2, index: 2)
            let added = ZoneKey(screenId: screen2, index: 3)
            let previous = ZoneOccupancyReconciler.occupiedZones(from: [
                .init(key: emptied, occupantWindowId: 1),
                .init(key: alreadyEmpty, occupantWindowId: nil),
                .init(key: removed, occupantWindowId: 2),
                .init(key: vacated, occupantWindowId: 3),
                .init(key: filled, occupantWindowId: 4)
            ])
            let current: [ZoneOccupancyReconciler.ZoneOccupantSnapshot] = [
                .init(key: emptied, occupantWindowId: nil),
                .init(key: alreadyEmpty, occupantWindowId: nil),
                .init(key: vacated, occupantWindowId: nil),
                .init(key: filled, occupantWindowId: 5),
                .init(key: added, occupantWindowId: nil)
            ]
            let eligible = ZoneOccupancyReconciler.newlyEmptiedZones(
                from: current, previouslyOccupied: previous, explicitlyVacated: [vacated]
            )
            check(eligible == [emptied], "only a newly empty zone that was not explicitly vacated can receive a promotion")

            let next = ZoneOccupancyReconciler.newlyEmptiedZones(
                from: current, previouslyOccupied: ZoneOccupancyReconciler.occupiedZones(from: current), explicitlyVacated: []
            )
            check(next.isEmpty, "an unchanged layout should not offer empty zones again when the exception expires")
        }

        do {
            let snapshots = [
                ZoneOccupancyReconciler.ZoneOccupantSnapshot(
                    key: ZoneKey(screenId: screen1, index: 1),
                    occupantWindowId: 101
                ),
                ZoneOccupancyReconciler.ZoneOccupantSnapshot(
                    key: ZoneKey(screenId: screen1, index: 2),
                    occupantWindowId: nil
                )
            ]
            let stale = ZoneOccupancyReconciler.staleOccupants(
                from: snapshots,
                liveWindowIds: [101]
            )
            check(stale.isEmpty, "live occupants should not be marked stale")
        }

        do {
            let snapshots = [
                ZoneOccupancyReconciler.ZoneOccupantSnapshot(
                    key: ZoneKey(screenId: screen1, index: 1),
                    occupantWindowId: 201
                ),
                ZoneOccupancyReconciler.ZoneOccupantSnapshot(
                    key: ZoneKey(screenId: screen2, index: 1),
                    occupantWindowId: 202
                )
            ]
            let stale = ZoneOccupancyReconciler.staleOccupants(
                from: snapshots,
                liveWindowIds: [202]
            )
            let expected = [
                ZoneOccupancyReconciler.StaleOccupant(
                    key: ZoneKey(screenId: screen1, index: 1),
                    windowId: 201
                )
            ]
            check(stale == expected, "missing occupant should be marked stale")
        }

        do {
            let snapshots = [
                ZoneOccupancyReconciler.ZoneOccupantSnapshot(
                    key: ZoneKey(screenId: screen1, index: 1),
                    occupantWindowId: 301
                ),
                ZoneOccupancyReconciler.ZoneOccupantSnapshot(
                    key: ZoneKey(screenId: screen1, index: 2),
                    occupantWindowId: 301
                )
            ]
            let stale = ZoneOccupancyReconciler.staleOccupants(
                from: snapshots,
                liveWindowIds: []
            )
            check(stale.count == 2, "duplicate stale occupants should be reported per zone")
            check(stale[0].key == ZoneKey(screenId: screen1, index: 1), "first stale zone key mismatch")
            check(stale[1].key == ZoneKey(screenId: screen1, index: 2), "second stale zone key mismatch")
        }
    }
}
