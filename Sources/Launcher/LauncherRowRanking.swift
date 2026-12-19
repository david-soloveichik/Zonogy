/// Ranks the Launcher's main list against what the user typed: launch items and windows together.

import Foundation

enum LauncherRowRanking {
    /// The rows that match `query`, best first:
    /// 1. By how many of `picks`, the query's last picks, count for the row (see `pickCount`).
    /// 2. By score: match quality, blended for a launch item with how recently its app was used
    ///    (`recencyRank`, 0 for the most recent). A window gets no credit for recency, so a launch
    ///    item comes first unless the window's title matches the query clearly better.
    /// 3. In the order given.
    ///
    /// `openWindowIds` holds every window that is open, whether it has a row or not (a full-screen
    /// window has none, and neither does one titled just as its app): that is how a pick's window
    /// is known to be open still. A window row whose window has closed since the rows were read is
    /// left out.
    static func rank(
        _ rows: [LauncherRow],
        query: String,
        picks: [LauncherPick],
        openWindowIds: Set<Int>,
        recencyRank: (LaunchItem) -> Int
    ) -> [LauncherRow] {
        rows.enumerated()
            .compactMap { index, row -> (row: LauncherRow, pickCount: Int, score: Double, index: Int)? in
                if case .window(let window, _) = row, let windowId = window.managedWindowId,
                   !openWindowIds.contains(windowId) {
                    return nil
                }
                guard let matchScore = row.matchScore(for: query) else { return nil }
                let matchQuality = matchScore * matchScore  // squared for emphasis
                var recencyScore = 0.0
                if case .item(let item) = row {
                    // Never-used apps (Int.max) treated as rank 50 for smooth continuity
                    let rank = recencyRank(item)
                    recencyScore = 1.0 / (1.0 + 0.03 * Double(rank == Int.max ? 50 : rank))
                }
                let pickCount = pickCount(for: row.pick, among: picks, openWindowIds: openWindowIds)
                return (row, pickCount, 0.7 * matchQuality + 0.3 * recencyScore, index)
            }
            .sorted { lhs, rhs in
                if lhs.pickCount != rhs.pickCount { return lhs.pickCount > rhs.pickCount }
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.index < rhs.index
            }
            .map(\.row)
    }

    /// How many of `picks` count for the row that `pick` stands for. For a launch item, the picks
    /// of that item. For a window, the picks of that very window, which are told apart only while
    /// the window they name is open. A pick of the app's windows that names no open window may
    /// have been any of them, so it counts for the ones that open picks do name, or for all of the
    /// app's windows when there are none.
    private static func pickCount(for pick: LauncherPick, among picks: [LauncherPick], openWindowIds: Set<Int>) -> Int {
        let samePicks = picks.filter { $0.itemKey == pick.itemKey }
        guard let windowId = pick.windowId else { return samePicks.count }

        let pickedOpenWindowIds = samePicks.compactMap(\.windowId).filter(openWindowIds.contains)
        guard !pickedOpenWindowIds.isEmpty else { return samePicks.count }
        guard pickedOpenWindowIds.contains(windowId) else { return 0 }
        return samePicks.count - pickedOpenWindowIds.filter { $0 != windowId }.count
    }
}
