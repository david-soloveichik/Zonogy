/// Immutable representation of a selectable, launchable item shown in the list.

import AppKit
import Foundation

struct LaunchItem: Identifiable {
    let url: URL
    let displayName: String
    let icon: NSImage?
    let kind: LaunchItemKind
    let alias: String?

    var id: URL { url }

    /// How well `query` matches the item's name or alias, whichever matches better (0.0 to 1.0),
    /// or nil when it matches neither. An alias that the query spells out exactly scores 1.0.
    func matchScore(for query: String) -> Double? {
        if let alias, alias.lowercased() == query.lowercased() {
            return 1.0
        }
        return [displayName, alias]
            .compactMap { $0 }
            .map { SubsequenceMatcher.scoreMatch(query: query, candidate: $0) }
            .filter(\.isMatch)
            .map(\.score)
            .max()
    }
}
