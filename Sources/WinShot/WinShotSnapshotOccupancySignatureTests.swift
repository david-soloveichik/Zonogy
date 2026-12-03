import Foundation

/// Guardrail tests for WinShot duplicate-snapshot occupancy signatures.
enum WinShotSnapshotOccupancySignatureTests {
    static func run() {
        do {
            let lhs = WinShotSnapshotOccupancySignature(
                presentZoneIndices: [1, 2, 3],
                tiledWindowIdsByZoneIndex: [1: 101, 3: 102],
                floatingZoneWindowId: nil
            )
            let rhs = WinShotSnapshotOccupancySignature(
                presentZoneIndices: [3, 2, 1],
                tiledWindowIdsByZoneIndex: [3: 102, 1: 101],
                floatingZoneWindowId: nil
            )
            check(lhs == rhs, "identical occupancy should compare equal")
        }

        do {
            let lhs = WinShotSnapshotOccupancySignature(
                presentZoneIndices: [1, 2],
                tiledWindowIdsByZoneIndex: [1: 201, 2: 202],
                floatingZoneWindowId: nil
            )
            let rhs = WinShotSnapshotOccupancySignature(
                presentZoneIndices: [1, 2],
                tiledWindowIdsByZoneIndex: [1: 202, 2: 201],
                floatingZoneWindowId: nil
            )
            check(lhs != rhs, "window-to-zone assignment should affect equality")
        }

        do {
            let lhs = WinShotSnapshotOccupancySignature(
                presentZoneIndices: [1, 2, 3],
                tiledWindowIdsByZoneIndex: [1: 301],
                floatingZoneWindowId: nil
            )
            let rhs = WinShotSnapshotOccupancySignature(
                presentZoneIndices: [1, 2],
                tiledWindowIdsByZoneIndex: [1: 301],
                floatingZoneWindowId: nil
            )
            check(lhs != rhs, "present-but-empty zones should affect equality")
        }

        do {
            let lhs = WinShotSnapshotOccupancySignature(
                presentZoneIndices: [1, 2],
                tiledWindowIdsByZoneIndex: [1: 401],
                floatingZoneWindowId: nil
            )
            let rhs = WinShotSnapshotOccupancySignature(
                presentZoneIndices: [1, 2],
                tiledWindowIdsByZoneIndex: [1: 401],
                floatingZoneWindowId: 402
            )
            check(lhs != rhs, "floating-zone occupancy should affect equality")
        }
    }
}
