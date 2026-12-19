import AppKit
import Foundation

/// Guardrail tests for `LauncherRowRanking`: launch items and windows share one ranking, in which
/// a launch item wins a comparable match and the picks made for a query come first. A window pick
/// counts for that window while it is known and open, and for its app's windows otherwise.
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
        func window(_ title: String, id: Int, app: String = "Editor") -> LauncherRow {
            .window(LauncherWindowItem(title: title, axElement: element, pid: 1, managedWindowId: id), app: item(app))
        }
        /// The ranked rows by what they show. Every window row is open unless its window is in
        /// `closed`, and so are the windows in `openWithoutRows` (full screen, say). `recencyRanks`
        /// goes by app name.
        func ranked(
            _ rows: [LauncherRow],
            for query: String,
            picks: [LauncherPick] = [],
            openWithoutRows: Set<Int> = [],
            closed: Set<Int> = [],
            recencyRanks: [String: Int] = [:]
        ) -> [String] {
            let rowWindowIds = rows.compactMap { row -> Int? in
                guard case .window(let window, _) = row else { return nil }
                return window.managedWindowId
            }
            return LauncherRowRanking.rank(
                rows,
                query: query,
                picks: picks,
                openWindowIds: openWithoutRows.union(rowWindowIds).subtracting(closed),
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
        let sourceWindow = window("AppController.swift — Zonogy", id: 1)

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
            ranked([.item(item("Fleetcast")), window("Lecture 21 notes", id: 2)], for: "lect")
                == ["Lecture 21 notes", "Fleetcast"],
            "a window whose title starts with the query should come before an app matched by scattered letters"
        )

        // Rows the query does not match are left out.
        check(
            ranked([zonogy, sourceWindow, window("Inbox", id: 3)], for: "zonogy")
                == ["Zonogy", "AppController.swift — Zonogy"],
            "a window whose title does not match should be left out"
        )

        // A window picked for the query comes before an app that was not. Another app's window
        // gains nothing from that pick.
        check(
            ranked(
                [zonogy, sourceWindow, window("Zonogy notes", id: 4, app: "Finder")],
                for: "zonogy",
                picks: [sourceWindow.pick]
            ) == ["AppController.swift — Zonogy", "Zonogy", "Zonogy notes"],
            "a picked window should come first, and another app's window should stay behind the app"
        )

        // Nor does the picked window's own app's other window, even one that matches better.
        let draftWindow = window("Prezonogy draft", id: 5)
        check(
            ranked([zonogy, sourceWindow, draftWindow], for: "zonogy", picks: [draftWindow.pick])
                == ["Prezonogy draft", "Zonogy", "AppController.swift — Zonogy"],
            "only the window picked should come before the app, not its app's other window"
        )

        // A pick read back from the history file no longer says which window it was, and neither
        // does one of a window that has closed: the app's windows all count it, and rank among
        // themselves by match.
        let unnamedPick = LauncherPick(itemKey: draftWindow.pick.itemKey)
        let closedWindowPick = LauncherPick(itemKey: draftWindow.pick.itemKey, windowId: 99)
        for pick in [unnamedPick, closedWindowPick] {
            check(
                ranked([zonogy, sourceWindow, draftWindow], for: "zonogy", picks: [pick])
                    == ["AppController.swift — Zonogy", "Prezonogy draft", "Zonogy"],
                "a pick that names no open window should lift its app's windows without favoring one"
            )
        }

        // Once one of them is picked again, such picks count for it alone.
        check(
            ranked([zonogy, sourceWindow, draftWindow], for: "zonogy", picks: [draftWindow.pick, unnamedPick, unnamedPick])
                == ["Prezonogy draft", "Zonogy", "AppController.swift — Zonogy"],
            "picks that name no open window should follow the window picked since"
        )
        check(
            ranked(
                [zonogy, sourceWindow, draftWindow],
                for: "zonogy",
                picks: [draftWindow.pick, unnamedPick, unnamedPick, zonogy.pick, zonogy.pick]
            ) == ["Prezonogy draft", "Zonogy", "AppController.swift — Zonogy"],
            "the window picked since should count the unnamed picks too, and so outrank an app picked twice"
        )

        // When two of them were picked since, such a pick counts for both, and not for a third.
        check(
            ranked(
                [zonogy, sourceWindow, draftWindow, window("Zonogy plan", id: 7)],
                for: "zonogy",
                picks: [sourceWindow.pick, draftWindow.pick, unnamedPick]
            ) == ["AppController.swift — Zonogy", "Prezonogy draft", "Zonogy", "Zonogy plan"],
            "a pick that names no open window should count for each window picked since, and for no other"
        )

        // A picked window that is open but no longer matches the query lifts nothing of its app.
        let inboxWindow = window("Inbox", id: 6)
        check(
            ranked([zonogy, sourceWindow, inboxWindow], for: "zonogy", picks: [inboxWindow.pick])
                == ["Zonogy", "AppController.swift — Zonogy"],
            "a pick of an open window that does not match should not lift its app's other windows"
        )

        // Nor does a picked window that is open but has no row (full screen, say), until it closes.
        let rowlessWindowPick = LauncherPick(itemKey: sourceWindow.pick.itemKey, windowId: 8)
        check(
            ranked([zonogy, sourceWindow], for: "zonogy", picks: [rowlessWindowPick], openWithoutRows: [8])
                == ["Zonogy", "AppController.swift — Zonogy"],
            "a pick of an open window without a row should not lift its app's other windows"
        )
        check(
            ranked([zonogy, sourceWindow], for: "zonogy", picks: [rowlessWindowPick])
                == ["AppController.swift — Zonogy", "Zonogy"],
            "once a picked window without a row closes, its pick should lift its app's windows"
        )

        // A row read before its window closed (its app quit while the Launcher was open, say) is left
        // out, so the pick of a sibling that closed with it cannot lift it.
        let mailDraftWindow = window("Mail draft", id: 9)
        check(
            ranked([.item(item("Mail")), inboxWindow, mailDraftWindow], for: "mail", picks: [inboxWindow.pick], closed: [6, 9])
                == ["Mail"],
            "a window row whose window has closed should be left out"
        )

        // An app picked more often than a window's app stays ahead of that window.
        let helper = LauncherRow.item(item("Zonogy Helper"))
        check(
            ranked(
                [zonogy, helper, sourceWindow],
                for: "zonogy",
                picks: [zonogy.pick, sourceWindow.pick, zonogy.pick]
            ) == ["Zonogy", "AppController.swift — Zonogy", "Zonogy Helper"],
            "an app picked more often than windows should stay ahead of them, and windows ahead of an unpicked app"
        )
    }
}
