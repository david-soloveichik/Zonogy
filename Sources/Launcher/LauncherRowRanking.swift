/// Ranks the Launcher's main list against what the user typed: launch items and windows together.

import Foundation

enum LauncherRowRanking {
    private struct Candidate {
        let row: LauncherRow
        let pickCount: Int
        let ownPickCount: Int
        let score: Double
        let index: Int
    }

    /// The rows that match `query`, best first:
    /// 1. By how many of `picks`, the query's last picks, were the row. A window counts the picks
    ///    of every window of its app, the part of a window pick that outlasts Zonogy.
    /// 2. By how many of them were this very window, which puts a window picked before ahead of
    ///    its app's other windows.
    /// 3. By score: match quality, blended for a launch item with how recently its app was used
    ///    (`recencyRank`, 0 for the most recent). A window gets no credit for recency, so a launch
    ///    item comes first unless the window's title matches the query clearly better.
    /// 4. In the order given.
    static func rank(
        _ rows: [LauncherRow],
        query: String,
        picks: [LauncherPick],
        recencyRank: (LaunchItem) -> Int
    ) -> [LauncherRow] {
        rows.enumerated()
            .compactMap { index, row -> Candidate? in
                guard let matchScore = row.matchScore(for: query) else { return nil }
                let matchQuality = matchScore * matchScore  // squared for emphasis
                var recencyScore = 0.0
                if case .item(let item) = row {
                    // Never-used apps (Int.max) treated as rank 50 for smooth continuity
                    let rank = recencyRank(item)
                    recencyScore = 1.0 / (1.0 + 0.03 * Double(rank == Int.max ? 50 : rank))
                }
                let pick = row.pick
                return Candidate(
                    row: row,
                    pickCount: picks.filter { $0.itemKey == pick.itemKey }.count,
                    ownPickCount: picks.filter { $0 == pick }.count,
                    score: 0.7 * matchQuality + 0.3 * recencyScore,
                    index: index
                )
            }
            .sorted { lhs, rhs in
                if lhs.pickCount != rhs.pickCount { return lhs.pickCount > rhs.pickCount }
                if lhs.ownPickCount != rhs.ownPickCount { return lhs.ownPickCount > rhs.ownPickCount }
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.index < rhs.index
            }
            .map(\.row)
    }
}
