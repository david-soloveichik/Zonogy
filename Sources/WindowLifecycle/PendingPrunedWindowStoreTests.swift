import Foundation

/// Guardrail tests for deferred-prune bookkeeping and per-process clearing rules.
enum PendingPrunedWindowStoreTests {
    static func run() {
        let pidA: pid_t = 101
        let pidB: pid_t = 202
        let date1 = Date(timeIntervalSince1970: 100)
        let date2 = Date(timeIntervalSince1970: 200)
        let now = Date(timeIntervalSince1970: 1_000)

        do {
            var store = PendingPrunedWindowStore()
            let identifier = ExternalWindowIdentifier(pid: pidA, cgWindowId: 11)
            let destination = TargetedZoneManager.TargetedDestination.tiled(
                ZoneKey(screenId: 77, index: 2)
            )
            let frame = CGRect(x: 10, y: 20, width: 300, height: 200)

            store.stage(
                identifier: identifier,
                windowId: 7,
                lastActiveTime: date1,
                preferredDestination: destination,
                frame: frame
            )
            let restored = store.restoreMatch(for: identifier)

            check(restored?.identifier == identifier, "restore should return the matching identifier")
            check(restored?.windowId == 7, "restore should preserve the original window id")
            check(restored?.lastActiveTime == date1, "restore should preserve recency metadata")
            check(restored?.preferredDestination == destination, "restore should preserve the original preferred destination")
            check(restored?.frame == frame, "restore should preserve the staged frame")
            check(store.restoreMatch(for: identifier) == nil, "restored entry should be removed from the store")
        }

        do {
            var store = PendingPrunedWindowStore()
            let identifier = ExternalWindowIdentifier(pid: pidA, cgWindowId: 22)

            store.stage(
                identifier: identifier,
                windowId: 8,
                lastActiveTime: date1,
                preferredDestination: .tiled(ZoneKey(screenId: 1, index: 1)),
                frame: nil
            )
            store.stage(
                identifier: identifier,
                windowId: 9,
                lastActiveTime: date2,
                preferredDestination: .floating(screenId: 2),
                frame: nil
            )

            let restored = store.restoreMatch(for: identifier)
            check(restored?.windowId == 9, "staging the same identifier again should replace the old window id")
            check(restored?.lastActiveTime == date2, "staging the same identifier again should replace recency metadata")
            check(restored?.preferredDestination == .floating(screenId: 2), "staging the same identifier again should replace preferred destination")
        }

        do {
            var store = PendingPrunedWindowStore()
            let samePidA = ExternalWindowIdentifier(pid: pidA, cgWindowId: 31)
            let samePidB = ExternalWindowIdentifier(pid: pidA, cgWindowId: 32)
            let otherPid = ExternalWindowIdentifier(pid: pidB, cgWindowId: 41)

            store.stage(identifier: samePidA, windowId: 3, lastActiveTime: date1, preferredDestination: nil, frame: nil)
            store.stage(identifier: samePidB, windowId: 4, lastActiveTime: nil, preferredDestination: .floating(screenId: 4), frame: nil)
            store.stage(identifier: otherPid, windowId: 5, lastActiveTime: date2, preferredDestination: .tiled(ZoneKey(screenId: 5, index: 1)), frame: nil)

            check(store.hasEntries(forPid: pidA), "store should report pending entries for pid A")
            check(store.hasEntries(forPid: pidB), "store should report pending entries for pid B")

            let cleared = store.clear(forPid: pidA)
            check(cleared.map(\.windowId) == [3, 4], "clearing a pid should remove only that pid's pending entries")
            check(!store.hasEntries(forPid: pidA), "clearing a pid should exhaust that pid's entries")
            check(store.hasEntries(forPid: pidB), "clearing one pid should not affect another pid")
            check(store.restoreMatch(for: otherPid)?.windowId == 5, "entries for other pids should remain restorable")
        }

        do {
            var store = PendingPrunedWindowStore()
            let recent = ExternalWindowIdentifier(pid: pidA, cgWindowId: 51)
            let old = ExternalWindowIdentifier(pid: pidA, cgWindowId: 52)
            let oldOtherPid = ExternalWindowIdentifier(pid: pidB, cgWindowId: 61)

            store.stage(
                identifier: recent,
                windowId: 11,
                lastActiveTime: nil,
                preferredDestination: nil,
                frame: nil,
                stagedAt: now.addingTimeInterval(-1.0)
            )
            store.stage(
                identifier: old,
                windowId: 12,
                lastActiveTime: nil,
                preferredDestination: nil,
                frame: nil,
                stagedAt: now.addingTimeInterval(-3.0)
            )
            store.stage(
                identifier: oldOtherPid,
                windowId: 13,
                lastActiveTime: nil,
                preferredDestination: nil,
                frame: nil,
                stagedAt: now.addingTimeInterval(-3.0)
            )

            let cleared = store.clearForNewManagedWindow(pid: pidA, now: now, graceInterval: 2.0)
            check(cleared.map(\.windowId) == [12], "new-window cleanup should clear old entries for the pid")
            check(store.restoreMatch(for: recent)?.windowId == 11, "new-window cleanup should preserve very recent entries")
            check(store.restoreMatch(for: oldOtherPid)?.windowId == 13, "new-window cleanup should not clear entries for other pids")
        }
    }
}
