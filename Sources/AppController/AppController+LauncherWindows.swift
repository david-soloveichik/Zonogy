/// Supplies chooser window lists and selects the preferred window for each app.
import AppKit

extension AppController: LauncherWindowProvider {
    /// Whether `window` gets a row in the window lists (the Launcher's and DockMenus'): every
    /// managed window, parked (minimized) and empty-title ones included, except a full-screen
    /// window. macOS controls that window's frame, so the move that selecting or dragging it
    /// implies cannot happen.
    private func isListedWindow(_ window: ManagedWindow) -> Bool {
        !isTrackedFullScreenWindow(window)
    }

    /// Whether `window` is one of `pid`'s rows in the per-app window lists. The list, the window
    /// count, and the app's preferred window all apply this one rule, so they always agree.
    private func isListedAppWindow(_ window: ManagedWindow, pid: pid_t) -> Bool {
        window.backing.pid == pid && isListedWindow(window)
    }

    /// The chooser row (Launcher, DockMenus, CmdTab) for `window`, which belongs to `app`. The
    /// title comes from the shared switcher resolver, read now: choosers show titles as they are
    /// (if a title cache is added later, each show must refresh it). Parked (minimized) windows
    /// get rows like any other, since choosers are how the user brings them back, and so do
    /// empty-title ones (Zonogy manages them): the resolver falls back to the open document
    /// filename, then the app name.
    func windowItem(for window: ManagedWindow, app: NSRunningApplication?) -> LauncherWindowItem {
        LauncherWindowItem(
            title: SwitcherWindowTitle.resolve(for: window.backing.element, appName: app?.localizedName),
            isPlacedInZone: isWindowVisiblyPlaced(window),
            axElement: window.backing.element,
            lastActiveTime: windowController.lastActiveTime(for: window.windowId),
            bundleIdentifier: app?.bundleIdentifier,
            pid: window.backing.pid,
            managedWindowId: window.windowId
        )
    }

    func windowsForApp(bundleIdentifier: String) -> [LauncherWindowItem] {
        guard let runningApp = ApplicationIdentity.runningApplication(bundleIdentifier: bundleIdentifier) else {
            return []
        }

        let pid = runningApp.processIdentifier

        // Use Zonogy's tracked windows as the source of truth, already ordered by shared recency semantics.
        return windowController.allWindowsOrderedByRecency()
            .filter { isListedAppWindow($0, pid: pid) }
            .map { windowItem(for: $0, app: runningApp) }
    }

    func windowsForAllApps() -> [LauncherWindowItem] {
        windowController.allWindowsOrderedByRecency()
            .filter(isListedWindow)
            .map { windowItem(for: $0, app: NSRunningApplication(processIdentifier: $0.backing.pid)) }
    }

    func openWindowIds() -> Set<Int> {
        Set(windowController.allWindows.map(\.windowId))
    }

    func windowCount(for bundleIdentifier: String) -> Int {
        guard let runningApp = ApplicationIdentity.runningApplication(bundleIdentifier: bundleIdentifier) else {
            return 0
        }

        let pid = runningApp.processIdentifier

        // Counts exactly the windows `windowsForApp` lists.
        return windowController.allWindows.reduce(into: 0) { count, window in
            if isListedAppWindow(window, pid: pid) {
                count += 1
            }
        }
    }

    func isDefaultWindowInZone(forBundleIdentifier bundleId: String) -> Bool {
        guard let preferredWindow = preferredManagedWindowForRunningApp(
            bundleIdentifier: bundleId,
            placedMainWindowYields: true
        ) else {
            return false
        }
        return isWindowVisiblyPlaced(preferredWindow)
    }

    // Serves both LauncherWindowProvider and CmdTabControllerDelegate: live placement
    // state for a chooser row (a destroyed window reads as not placed, and a window parked
    // behind a full-screen Space reads as not placed — effectively minimized).
    func isWindowPlacedInZone(managedWindowId: Int) -> Bool {
        windowController.window(withId: managedWindowId).map(isWindowVisiblyPlaced) ?? false
    }

    /// Returns the preferred window for a running app based on configuration:
    /// - If app has `hasMainWindow: true`: returns window with lowest CGWindowID, unless
    ///   `placedMainWindowYields` and that window is already placed in a zone (the Launcher's rule:
    ///   with the main window open, selecting the app most likely asks for another window)
    /// - Otherwise: returns the same window as selecting the app, drilling into window list, and opening
    ///   the first window row (not-in-zone first, then recency)
    /// - Returns nil if the app is not running or has no listed windows (see `isListedAppWindow`)
    internal func preferredManagedWindowForRunningApp(
        bundleIdentifier: String,
        placedMainWindowYields: Bool
    ) -> ManagedWindow? {
        guard let runningApp = ApplicationIdentity.runningApplication(bundleIdentifier: bundleIdentifier) else {
            return nil
        }

        let pid = runningApp.processIdentifier

        // Exactly the windows `windowsForApp` lists, so the Dock click action, app-row drags, and
        // the app-row in-zone indicator resolve one of the app's rows, never a full-screen window.
        let eligibleWindows = windowController.allWindows.filter { isListedAppWindow($0, pid: pid) }

        guard !eligibleWindows.isEmpty else {
            return nil
        }

        // Check if this app prefers the "main window" (lowest CGWindowID)
        let prefersMainWindow = windowController.applicationExceptionPolicy.hasMainWindow(forBundleIdentifier: bundleIdentifier)

        let candidates = eligibleWindows.map { window in
            PreferredWindowSelection.Candidate(
                windowId: window.windowId,
                cgWindowId: window.backing.cgWindowId,
                // Visible placement, so app clicks and drags pick the same window the list's
                // ordering puts first (a parked window counts as minimized there too).
                isPlacedInZone: isWindowVisiblyPlaced(window),
                lastActiveTime: windowController.lastActiveTime(for: window.windowId)
            )
        }

        guard let selected = PreferredWindowSelection.selectPreferredWindow(
            from: candidates,
            prefersMainWindow: prefersMainWindow,
            placedMainWindowYields: placedMainWindowYields
        ) else {
            return nil
        }

        Logger.debug(
            "Launcher: App \(bundleIdentifier) selecting window \(selected.windowId) " +
                "(CGWindowID \(selected.cgWindowId), placed=\(selected.isPlacedInZone), " +
                "hasMainWindow=\(prefersMainWindow), placedMainWindowYields=\(placedMainWindowYields))"
        )

        let windowsById = Dictionary(uniqueKeysWithValues: eligibleWindows.map { ($0.windowId, $0) })
        return windowsById[selected.windowId]
    }
}
