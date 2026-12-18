import CoreGraphics
import Foundation

/// Checks which occupants the chooser shows, which a restore keeps (including their order), and
/// which window a restore focuses.
enum WinShotSnapshotOccupantOrderTests {
    static func run() {
        func identity(_ windowId: Int) -> WindowIdentity {
            WindowIdentity(
                windowId: windowId,
                externalIdentifier: ExternalWindowIdentifier(pid: 0, cgWindowId: windowId),
                bundleIdentifier: "app.\(windowId)",
                windowTitle: nil
            )
        }

        func snapshot(zones: [Int: Int], floating: Int?) -> WinShotSnapshot {
            WinShotSnapshot(
                id: UUID(),
                screenId: 0,
                createdAt: Date(timeIntervalSinceReferenceDate: 0),
                supersededAt: nil,
                layoutBounds: .zero,
                zoneCount: zones.count,
                zoneFrames: Dictionary(uniqueKeysWithValues: zones.keys.map { ($0, CGRect.zero) }),
                rememberedTiledWindowSizesByZoneIndex: [:],
                zoneAssignments: zones.mapValues { identity($0) },
                floatingZoneOccupant: floating.map { identity($0) },
                floatingZoneFrame: nil,
                activeWindowId: nil,
                thumbnail: nil
            )
        }

        // Tiling zones in ascending index order; the floating-zone occupant is excluded (it is shown
        // on a separate row).
        check(snapshot(zones: [3: 30, 1: 10, 2: 20], floating: 99).tilingOccupantsByZoneOrder.map(\.windowId) == [10, 20, 30],
               "tiling zones ascending by index, floating occupant excluded")

        // No floating occupant: tiling zones in ascending order.
        check(snapshot(zones: [2: 20, 1: 10], floating: nil).tilingOccupantsByZoneOrder.map(\.windowId) == [10, 20],
               "tiling zones ascending by index")

        // Floating-only snapshot has no tiling occupants.
        check(snapshot(zones: [:], floating: 99).tilingOccupantsByZoneOrder.isEmpty,
               "floating-only snapshot has no tiling occupants")

        // A four-zone snapshot opened under a three-zone layout drops its fourth occupant.
        // Preserve the order of the remaining assignments and of the windows to minimize.
        let saved = snapshot(zones: [1: 10, 2: 20, 3: 30, 4: 40], floating: 99)
        let plan = WinShotRestorePlan(snapshot: saved, maxZoneCount: 3, currentWindowIds: [70, 99, 40, 10, 60])
        let expected = saved.zoneAssignments.compactMap { $0.key == 4 ? nil : $0.value.windowId }
        check(plan.zoneCount == 3 && plan.tiled.map { $0.identity.windowId } == expected,
              "restore should keep the snapshot's assignment order within the layout limit")
        check(plan.floating?.identity.windowId == 99, "the floating occupant survives a smaller tiling layout")
        check(plan.removedWindowIds == [70, 40, 60], "minimize only replaced occupants, in their original order")

        let smaller = WinShotRestorePlan(
            snapshot: snapshot(zones: [1: 10], floating: nil),
            maxZoneCount: 4,
            currentWindowIds: [10, 99]
        )
        check(smaller.zoneCount == 1 && smaller.floating == nil && smaller.removedWindowIds == [99],
              "a larger layout should preserve the saved zone count and remove an unsaved floating occupant")

        // A restore focuses the window that was active at capture when it restores that window.
        func active(recorded: Int?, tiled: [Int], floating: Int?, floatingFirst: Bool = false,
                    recency: [Int] = [30, 20, 10, 99]) -> Int? {
            WinShotRestorePlan.activeWindowId(
                recorded: recorded,
                restoredTiledWindowIds: tiled,
                restoredFloatingWindowId: floating,
                floatingFirst: floatingFirst,
                windowIdsByRecency: recency
            )
        }
        check(active(recorded: 10, tiled: [10, 20], floating: 99) == 10, "the recorded tiled window is focused")
        // While tiled windows can cover the floating window, a restored floating window comes first.
        check(active(recorded: 10, tiled: [10, 20], floating: 99, floatingFirst: true) == 99,
              "a floating window tiles can cover is focused instead of the recorded tiled window")
        check(active(recorded: 10, tiled: [10, 20], floating: nil, floatingFirst: true) == 10,
              "without a floating window, the recorded tiled window is focused")
        check(active(recorded: 99, tiled: [10, 20], floating: 99) == 99, "the recorded floating window is focused")
        // With none recorded, or one the restore leaves out (closed, or in full screen), the floating
        // window is focused, or else the most recently used restored tiled window.
        check(active(recorded: nil, tiled: [10, 20], floating: 99) == 99, "no record: the floating window is focused")
        check(active(recorded: 40, tiled: [10, 20], floating: 99) == 99, "a record left out of the restore falls back")
        check(active(recorded: nil, tiled: [10, 20], floating: nil) == 20, "no floating window: the most recent tiled one")
        check(active(recorded: nil, tiled: [10, 20], floating: nil, recency: [30]) == 10,
              "windows with no recency still yield a restored window")
        check(active(recorded: 10, tiled: [], floating: nil) == nil, "nothing restored: nothing to focus")
    }
}
