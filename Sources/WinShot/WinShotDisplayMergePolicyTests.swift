import CoreGraphics
import Foundation

/// Guardrail tests for merging a disconnected display's WinShot snapshots onto a neighbor.
enum WinShotDisplayMergePolicyTests {
    static func run() {
        // MARK: Host display choice

        let removed = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let rightNeighbor = CGRect(x: 1000, y: 0, width: 1000, height: 600)   // shares the full 600pt edge
        let aboveNeighbor = CGRect(x: 0, y: 600, width: 800, height: 500)     // shares an 800pt edge
        let cornerNeighbor = CGRect(x: 1000, y: 600, width: 500, height: 500) // touches at a corner only
        let farNeighbor = CGRect(x: 2000, y: 0, width: 1000, height: 600)     // 1000pt away

        check(
            WinShotDisplayMergePolicy.hostScreenId(forRemovedFrame: removed, remainingFrames: [:]) == nil,
            "no remaining display means no host"
        )
        check(
            WinShotDisplayMergePolicy.hostScreenId(
                forRemovedFrame: removed,
                remainingFrames: [1: rightNeighbor, 2: aboveNeighbor, 3: cornerNeighbor, 4: farNeighbor]
            ) == 2,
            "the display sharing the longest edge hosts the snapshots"
        )
        check(
            WinShotDisplayMergePolicy.hostScreenId(
                forRemovedFrame: removed,
                remainingFrames: [1: rightNeighbor, 3: cornerNeighbor, 4: farNeighbor]
            ) == 1,
            "an edge-sharing display beats a corner-touching one"
        )
        check(
            WinShotDisplayMergePolicy.hostScreenId(
                forRemovedFrame: removed,
                remainingFrames: [3: cornerNeighbor, 4: farNeighbor]
            ) == 3,
            "a touching display beats one that sits apart"
        )
        check(
            WinShotDisplayMergePolicy.hostScreenId(
                forRemovedFrame: removed,
                remainingFrames: [4: farNeighbor, 5: CGRect(x: 0, y: 900, width: 1000, height: 600)]
            ) == 5,
            "among displays sitting apart, the nearest gap wins"
        )
        // Two full-height neighbors on either side (the middle display of a row is removed).
        check(
            WinShotDisplayMergePolicy.hostScreenId(
                forRemovedFrame: removed,
                remainingFrames: [7: rightNeighbor, 6: CGRect(x: -1000, y: 0, width: 1000, height: 600)]
            ) == 6,
            "an equal shared edge breaks the tie toward the lowest display id"
        )
        // Equally far apart: the display facing the removed one across more of its width/height wins.
        check(
            WinShotDisplayMergePolicy.hostScreenId(
                forRemovedFrame: removed,
                remainingFrames: [4: farNeighbor, 8: CGRect(x: 0, y: 1600, width: 1000, height: 600)]
            ) == 8,
            "among equally distant displays, the larger facing overlap wins"
        )

        // MARK: Merging the lists

        // Each snapshot is of its own arrangement (its own floating window) unless given `windowId`.
        // A nil `supersededAt` marks a display's live snapshot.
        var nextWindowId = 0
        func snapshot(
            screenId: CGDirectDisplayID,
            supersededAt: Date? = nil,
            windowId: Int? = nil
        ) -> WinShotSnapshot {
            nextWindowId += 1
            return WinShotSnapshot(
                id: UUID(),
                screenId: screenId,
                supersededAt: supersededAt,
                layoutBounds: .zero,
                zoneCount: 0,
                zoneFrames: [:],
                rememberedTiledWindowSizesByZoneIndex: [:],
                zoneAssignments: [:],
                floatingZoneOccupant: WindowIdentity(windowId: windowId ?? nextWindowId, bundleIdentifier: nil, windowTitle: nil),
                floatingZoneFrame: nil,
                activeWindowId: nil,
                thumbnail: nil
            )
        }

        let base = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let disconnectedAt = base.addingTimeInterval(500)
        // Removed display 2: its live arrangement over one that left the screen at +450.
        let removedLive = snapshot(screenId: 2)
        let removedOlder = snapshot(screenId: 2, supersededAt: base.addingTimeInterval(450))
        // Host display 1: its live arrangement over one that left the screen at +400.
        let hostLive = snapshot(screenId: 1)
        let hostOlder = snapshot(screenId: 1, supersededAt: base.addingTimeInterval(400))

        let afterRemoval = WinShotDisplayMergePolicy.lists(
            afterDisconnecting: 2,
            into: 1,
            disconnectedAt: disconnectedAt,
            from: [1: [hostLive, hostOlder], 2: [removedLive, removedOlder]]
        )
        let merged = afterRemoval[1] ?? []
        check(afterRemoval[2] == nil, "the removed display no longer has a list of its own")
        check(
            merged.map(\.id) == [hostLive.id, removedLive.id, removedOlder.id, hostOlder.id],
            "merged list interleaves both displays most recently on screen first, so the limit trims the least recently used"
        )
        check(
            merged.first(where: { $0.id == removedLive.id })?.supersededAt == disconnectedAt,
            "the removed display's live arrangement ends at the disconnect"
        )
        check(
            merged.first(where: { $0.id == removedOlder.id })?.supersededAt == base.addingTimeInterval(450),
            "an already superseded snapshot keeps its last-on-screen time"
        )
        check(
            merged.filter { !$0.hasBeenSuperseded }.map(\.id) == [hostLive.id],
            "the host's live arrangement leads the merged list and is the only one that reads as live"
        )

        // Both displays have a snapshot of one arrangement (it was opened on the other display, say):
        // only the one on screen more recently stays, whichever display it came from.
        let removedShared = snapshot(screenId: 2, supersededAt: base.addingTimeInterval(300), windowId: 99)
        let hostShared = snapshot(screenId: 1, supersededAt: base.addingTimeInterval(200), windowId: 99)
        let mergedShared = WinShotDisplayMergePolicy.lists(
            afterDisconnecting: 2,
            into: 1,
            disconnectedAt: disconnectedAt,
            from: [1: [hostLive, hostShared], 2: [removedLive, removedShared]]
        )[1] ?? []
        check(
            mergedShared.map(\.id) == [hostLive.id, removedLive.id, removedShared.id]
                && mergedShared.filter { !$0.hasBeenSuperseded }.map(\.id) == [hostLive.id],
            "a merged list keeps only the more recent snapshot of an arrangement both displays have"
        )
        let mergedSharedHostNewer = WinShotDisplayMergePolicy.lists(
            afterDisconnecting: 1,
            into: 2,
            disconnectedAt: disconnectedAt,
            from: [1: [hostLive, hostShared], 2: [removedLive, removedShared]]
        )[2] ?? []
        check(
            mergedSharedHostNewer.map(\.id) == [removedLive.id, hostLive.id, removedShared.id]
                && mergedSharedHostNewer.filter { !$0.hasBeenSuperseded }.map(\.id) == [removedLive.id],
            "the host's own snapshot of a shared arrangement stays when it was on screen more recently"
        )
        // Display 2 reconnects in the refresh that merged display 1 onto it, and takes back its own
        // snapshots from display 3: one snapshot of an arrangement both displays had stays.
        check(
            WinShotDisplayMergePolicy.lists(
                afterConnecting: 2,
                from: [2: [hostShared], 3: [removedShared]]
            )[2]?.map(\.id) == [removedShared.id],
            "reconnecting keeps only the more recent snapshot of an arrangement merged onto the display meanwhile"
        )

        // No display remains to host: the list stays in place, its live arrangement still stamped.
        let noHost = WinShotDisplayMergePolicy.lists(
            afterDisconnecting: 2,
            into: nil,
            disconnectedAt: disconnectedAt,
            from: [2: [removedLive, removedOlder]]
        )
        check(
            noHost[2]?.map(\.id) == [removedLive.id, removedOlder.id]
                && noHost[2]?.first?.supersededAt == disconnectedAt,
            "without a host the snapshots stay put and the live arrangement still ends at the disconnect"
        )

        // A removed list whose front was already superseded (its live arrangement's snapshot was
        // removed earlier) is not re-stamped.
        let staleFront = snapshot(screenId: 2, supersededAt: base.addingTimeInterval(50))
        let mergedStale = WinShotDisplayMergePolicy.lists(
            afterDisconnecting: 2, into: 1, disconnectedAt: disconnectedAt, from: [2: [staleFront]]
        )
        check(
            mergedStale[1]?.first?.supersededAt == base.addingTimeInterval(50),
            "a stale front snapshot is not re-stamped at the disconnect"
        )
        check(
            WinShotDisplayMergePolicy.lists(afterDisconnecting: 2, into: 1, disconnectedAt: disconnectedAt, from: [1: [hostLive]])[1]?.count == 1,
            "removing a display without snapshots leaves the host untouched"
        )

        // MARK: Reconnecting

        // Captured on the host while display 2 was away, when the host's live arrangement left the
        // screen: belongs to the host and stays there.
        let hostWhileMerged = snapshot(screenId: 1)
        var hostList = merged
        hostList[0].supersededAt = base.addingTimeInterval(600)
        let afterReconnect = WinShotDisplayMergePolicy.lists(
            afterConnecting: 2,
            from: [1: [hostWhileMerged] + hostList]
        )
        check(
            afterReconnect[2]?.map(\.id) == [removedLive.id, removedOlder.id],
            "a reconnected display gets back its own snapshots, most recent first"
        )
        check(
            afterReconnect[1]?.map(\.id) == [hostWhileMerged.id, hostLive.id, hostOlder.id],
            "the host keeps its own snapshots, including those captured while hosting"
        )
        check(
            WinShotDisplayMergePolicy.lists(afterConnecting: 3, from: [1: merged])[3] == nil,
            "a display with no snapshots anywhere gets no list"
        )
        let scattered = WinShotDisplayMergePolicy.lists(
            afterConnecting: 2,
            from: [1: [removedOlder], 3: [merged[1]]]
        )
        check(
            scattered[2]?.map(\.id) == [removedLive.id, removedOlder.id] && scattered[1] == nil && scattered[3] == nil,
            "reconnecting gathers a display's snapshots from every list and drops emptied lists"
        )

        // Cascade: display 2 merged onto 1, then 1 onto 3. Disconnecting display 1 stamps its own live
        // arrangement and leaves the merged ones as they were. Reconnecting 2 pulls its snapshots out
        // of 3's list; display 1's stay there until 1 itself returns.
        let cascaded = WinShotDisplayMergePolicy.lists(
            afterDisconnecting: 1, into: 3, disconnectedAt: base.addingTimeInterval(700), from: afterRemoval
        )
        check(
            cascaded[3]?.first(where: { $0.id == hostLive.id })?.supersededAt == base.addingTimeInterval(700)
                && cascaded[3]?.first(where: { $0.id == removedLive.id })?.supersededAt == disconnectedAt,
            "disconnecting a host stamps its own live arrangement, not the snapshots merged onto it"
        )
        let cascadeReconnect2 = WinShotDisplayMergePolicy.lists(afterConnecting: 2, from: cascaded)
        check(
            cascadeReconnect2[2]?.map(\.id) == [removedLive.id, removedOlder.id]
                && cascadeReconnect2[3]?.map(\.id) == [hostLive.id, hostOlder.id],
            "a display reconnecting after a cascade of merges reclaims its snapshots from the final host"
        )
        let cascadeReconnect1 = WinShotDisplayMergePolicy.lists(afterConnecting: 1, from: cascadeReconnect2)
        check(
            cascadeReconnect1[1]?.map(\.id) == [hostLive.id, hostOlder.id] && cascadeReconnect1[3] == nil,
            "the intermediate host reclaims its own snapshots when it returns"
        )
    }
}
