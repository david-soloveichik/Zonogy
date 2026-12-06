/// Ranks the Launcher's main list against what the user typed: launch items and windows together.

import Foundation

enum LauncherRowRanking {
    /// The rows that match `query`, best first:
    /// 1. By `pickCount`: how many of the query's last picks were the row.
    /// 2. By score: match quality, blended for a launch item with how recently its app was used
    ///    (`recencyRank`, 0 for the most recent). A window gets no credit for recency, so a launch
    ///    item comes first unless the window's title matches the query clearly better.
    /// 3. In the order given.
    static func rank(
        _ rows: [LauncherRow],
        query: String,
        pickCount: (LauncherRow) -> Int,
        recencyRank: (LaunchItem) -> Int
    ) -> [LauncherRow] {
        rows.enumerated()
            .compactMap { index, row -> (row: LauncherRow, pickCount: Int, score: Double, index: Int)? in
                guard let matchScore = row.matchScore(for: query) else { return nil }
                let matchQuality = matchScore * matchScore  // squared for emphasis
                var recencyScore = 0.0
                if case .item(let item) = row {
                    // Never-used apps (Int.max) treated as rank 50 for smooth continuity
                    let rank = recencyRank(item)
                    recencyScore = 1.0 / (1.0 + 0.03 * Double(rank == Int.max ? 50 : rank))
                }
                return (row, pickCount(row), 0.7 * matchQuality + 0.3 * recencyScore, index)
            }
            .sorted { lhs, rhs in
                if lhs.pickCount != rhs.pickCount { return lhs.pickCount > rhs.pickCount }
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.index < rhs.index
            }
            .map(\.row)
    }
}
