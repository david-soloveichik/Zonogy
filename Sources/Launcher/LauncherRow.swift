/// One row of the Launcher's main list: a launch item, or a window found by its title.

import Foundation

enum LauncherRow: Identifiable, Equatable {
    case item(LaunchItem)
    /// A window, with its app as a launch item: the row shows the app's icon and name.
    case window(LauncherWindowItem, app: LaunchItem)

    enum ID: Hashable {
        case item(URL)
        case window(UUID)
    }

    var id: ID {
        switch self {
        case .item(let item):
            return .item(item.url)
        case .window(let window, _):
            return .window(window.id)
        }
    }

    /// What picking the row adds to the query's history.
    var pick: LauncherPick {
        switch self {
        case .item(let item):
            return LauncherPick(itemKey: LaunchItemUsageStore.normalizedItemKey(for: item.url))
        case .window(let window, let app):
            return LauncherPick(itemKey: LauncherPick.windowKey(appURL: app.url), windowId: window.managedWindowId)
        }
    }

    /// How well `query` matches the row (0.0 to 1.0), or nil when it does not: a launch item by
    /// its name or alias, a window by its title.
    func matchScore(for query: String) -> Double? {
        switch self {
        case .item(let item):
            return item.matchScore(for: query)
        case .window(let window, _):
            let match = SubsequenceMatcher.scoreMatch(query: query, candidate: window.title)
            return match.isMatch ? match.score : nil
        }
    }

    /// Equal rows show the same thing: a launch item goes by its identity, and a window row by
    /// its placement too (see `LauncherWindowItem`'s equality).
    static func == (lhs: LauncherRow, rhs: LauncherRow) -> Bool {
        switch (lhs, rhs) {
        case (.item(let lhsItem), .item(let rhsItem)):
            return lhsItem.url == rhsItem.url
        case (.window(let lhsWindow, _), .window(let rhsWindow, _)):
            return lhsWindow == rhsWindow
        default:
            return false
        }
    }
}

extension Array where Element == LauncherRow {
    /// The same rows with each window's placed-in-zone flag re-read through the resolver.
    func refreshingPlacement(isPlacedInZone: (Int) -> Bool) -> [LauncherRow] {
        map { row in
            guard case .window(let window, let app) = row else { return row }
            return .window(window.refreshingPlacement(isPlacedInZone: isPlacedInZone), app: app)
        }
    }
}
