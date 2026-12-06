/// One pick in a Launcher query's history: a launch item, or a window of an app.

import Foundation

struct LauncherPick: Equatable {
    /// What was picked, as the history file keeps it: a launch item's path, or for a window its
    /// app (see `windowKey`). A window's title changes, so its app is all that lasts of it.
    let itemKey: String
    /// Which window it was, by Zonogy's id for it. The id means nothing once Zonogy quits, so it
    /// is never saved: nil for a launch item, and for a window pick read back from the file.
    var windowId: Int?

    /// The item key of a pick of any window of the app at `appURL`.
    static func windowKey(appURL: URL) -> String {
        "window:" + LaunchItemUsageStore.normalizedItemKey(for: appURL)
    }
}
