import AppKit
import Foundation

/// Guardrail tests for `LauncherRowRanking`: launch items and windows share one ranking, in which
/// a launch item wins a comparable match and the picks made for a query come first.
enum LauncherRowRankingTests {
    static func run() {
        // A local AX element token; never sent to the AX server, so no permissions involved.
        let element = AXUIElementCreateApplication(getpid())

        func item(_ name: String) -> LaunchItem {
            LaunchItem(
                url: URL(fileURLWithPath: "/Applications/\(name).app"),
                displayName: name,
                icon: nil,
                kind: .application,
                alias: nil
            )
        }
        func window(_ title: String) -> LauncherRow {
            .window(LauncherWindowItem(title: title, axElement: element, pid: 1), app: item("Editor"))
        }
        /// The ranked rows by what they show. `picks` goes by usage key, `recencyRanks` by app name.
        func ranked(
            _ rows: [LauncherRow],
            for query: String,
            picks: [String: Int] = [:],
            recencyRanks: [String: Int] = [:]
        ) -> [String] {
            LauncherRowRanking.rank(
                rows,
                query: query,
                pickCount: { picks[$0.usageKey] ?? 0 },
                recencyRank: { recencyRanks[$0.displayName] ?? Int.max }
            ).map { row in
                switch row {
                case .item(let item):
                    return item.displayName
                case .window(let window, _):
                    return window.title
                }
            }
        }

        let zonogy = LauncherRow.item(item("Zonogy"))
        let sourceWindow = window("AppController.swift — Zonogy")
        let specWindow = window("SPECIFICATION.md — Zonogy")

        // A launch item wins a match as good as a window's: the window gets no credit for recency,
        // and even the least recently used app gets some.
        check(
            ranked([sourceWindow, zonogy], for: "zonogy") == ["Zonogy", "AppController.swift — Zonogy"],
            "an app should come before a window that matches as well"
        )
        check(
            ranked([sourceWindow, zonogy], for: "zonogy", recencyRanks: ["Zonogy": 499])
                == ["Zonogy", "AppController.swift — Zonogy"],
            "an app should come before a window that matches as well, however long ago it was used"
        )

        // A window wins over a launch item whose name matches clearly worse.
        check(
            ranked([.item(item("Folder Actions Setup")), window("Lecture 21 notes")], for: "lect")
                == ["Lecture 21 notes", "Folder Actions Setup"],
            "a window whose title starts with the query should come before an app matched by scattered letters"
        )

        // Rows the query does not match are left out.
        check(
            ranked([zonogy, sourceWindow, window("Inbox")], for: "zonogy") == ["Zonogy", "AppController.swift — Zonogy"],
            "a window whose title does not match should be left out"
        )

        // Picks for the query come first. Windows share one pick count, and those that rank the
        // same keep the order given.
        let windowPicks = [LaunchItemUsageStore.windowItemKey: 1]
        check(
            ranked([zonogy, sourceWindow, specWindow], for: "zonogy", picks: windowPicks)
                == ["AppController.swift — Zonogy", "SPECIFICATION.md — Zonogy", "Zonogy"],
            "once a window was picked for the query, every matching window should come before an unpicked app"
        )
        let helper = LauncherRow.item(item("Zonogy Helper"))
        check(
            ranked(
                [zonogy, helper, sourceWindow],
                for: "zonogy",
                picks: [zonogy.usageKey: 2, LaunchItemUsageStore.windowItemKey: 1]
            ) == ["Zonogy", "AppController.swift — Zonogy", "Zonogy Helper"],
            "an app picked more often than windows should stay ahead of them, and windows ahead of an unpicked app"
        )
    }
}
