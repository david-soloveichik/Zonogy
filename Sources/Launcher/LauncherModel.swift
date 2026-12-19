/// State management for the launcher, integrated with Zonogy's window management

import AppKit
import Foundation

/// Protocol for providing window information from Zonogy's window controller
protocol LauncherWindowProvider: AnyObject {
    /// One app's window rows, most recently used first.
    func windowsForApp(bundleIdentifier: String) -> [LauncherWindowItem]
    /// The rows `windowsForApp` gives, for every app at once, most recently used first.
    func windowsForAllApps() -> [LauncherWindowItem]
    /// The managed ids of every open window, including those that get no row (a full-screen window).
    func openWindowIds() -> Set<Int>
    func windowCount(for bundleIdentifier: String) -> Int
    func isDefaultWindowInZone(forBundleIdentifier bundleId: String) -> Bool
    func isWindowPlacedInZone(managedWindowId: Int) -> Bool
}

@MainActor
final class LauncherModel: ObservableObject {
    @Published var query: String = "" {
        didSet {
            switch mode {
            case .appList:
                updateRows(preserveSelection: false)
            case .windowList:
                updateFilteredWindowItems()
            }
        }
    }

    /// The main list: the launch items, and once the user types, also the windows whose titles
    /// match.
    @Published private(set) var rows: [LauncherRow] = []
    @Published var selectedRowID: LauncherRow.ID?

    @Published private(set) var mode: LauncherMode = .appList
    @Published private(set) var filteredWindowItems: [LauncherWindowItem] = []
    @Published var selectedWindowId: UUID?
    @Published private(set) var windowModeAppIcon: NSImage?
    @Published private(set) var runningBundleIdentifiers: Set<String> = []
    @Published private(set) var appsWithDefaultWindowInZoneBundleIdentifiers: Set<String> = []
    @Published private(set) var windowCountsByBundleIdentifier: [String: Int] = [:]
    @Published private(set) var focusSearchFieldToken: Int = 0
    /// True when the Option modifier is currently held. While true, application rows in
    /// app-list mode swap their `[count >]` chevron for a non-interactive "+" badge and
    /// selecting such a row opens a new window of that app instead of the default action.
    @Published var isOptionHeld: Bool = false

    var isAppHeaderSelected: Bool {
        if case .windowList = mode {
            return selectedWindowId == nil
        }
        return false
    }

    weak var windowProvider: LauncherWindowProvider? {
        didSet {
            refreshDefaultWindowZoneStatus()
        }
    }

    private var windowItems: [LauncherWindowItem] = []
    private var savedAppQuery: String = ""
    /// The launch items, in alphabetical order.
    private var allItems: [LaunchItem] = []
    /// Every window the main list can find, read when the user starts typing (see
    /// `loadWindowRows`). Nil while nothing is typed.
    private var searchableWindowRows: [LauncherRow]?
    private var runningApplicationsObservation: NSKeyValueObservation?
    private var defaultCenterObservers: [NSObjectProtocol] = []

    private var usageStore: LaunchItemUsageStore { LaunchItemUsageStore.shared }

    init() {
        reloadItems()
        refreshRunningApps()
        observeRunningApplications()
        setupCacheObservers()
    }

    deinit {
        let defaultCenter = NotificationCenter.default
        for observer in defaultCenterObservers {
            defaultCenter.removeObserver(observer)
        }
    }

    /// Refreshes running state as applications launch and quit. `runningApplications` covers every
    /// application, unlike NSWorkspace's launch and termination notifications, which skip agents (such
    /// as menu bar apps) and applications that turn background-only while quitting (Find My).
    private func observeRunningApplications() {
        runningApplicationsObservation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshRunningApps()
            }
        }
    }

    private func setupCacheObservers() {
        let observer = NotificationCenter.default.addObserver(
            forName: .launcherAppCacheDidLoad,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.reloadItems(preserveSelection: true)
            }
        }
        defaultCenterObservers = [observer]
    }

    private func refreshRunningApps() {
        runningBundleIdentifiers = ApplicationIdentity.runningBundleIdentifiers()
        refreshDefaultWindowZoneStatus()
    }

    func refreshDefaultWindowZoneStatus() {
        var result: Set<String> = []
        for bundleId in runningBundleIdentifiers {
            guard windowProvider?.isDefaultWindowInZone(forBundleIdentifier: bundleId) == true else {
                continue
            }
            result.insert(bundleId)
        }
        appsWithDefaultWindowInZoneBundleIdentifiers = result
        refreshWindowCounts()
    }

    /// Re-reads each window row's placed-in-zone flag from the provider so the window icon
    /// glyphs track minimizes, closes, and restores that land while the Launcher is open.
    /// Rows are deliberately not reordered mid-open; the next list rebuild applies the
    /// usual not-in-zone-first ordering.
    func refreshWindowItemPlacementStates() {
        guard let windowProvider else { return }
        let resolve: (Int) -> Bool = { windowProvider.isWindowPlacedInZone(managedWindowId: $0) }
        windowItems = windowItems.refreshingPlacement(isPlacedInZone: resolve)
        let refreshedFiltered = filteredWindowItems.refreshingPlacement(isPlacedInZone: resolve)
        if refreshedFiltered != filteredWindowItems {
            filteredWindowItems = refreshedFiltered
        }
        // The main list has window rows only while something is typed.
        guard let windowRows = searchableWindowRows else { return }
        searchableWindowRows = windowRows.refreshingPlacement(isPlacedInZone: resolve)
        let refreshedRows = rows.refreshingPlacement(isPlacedInZone: resolve)
        if refreshedRows != rows {
            rows = refreshedRows
        }
    }

    func refreshWindowCounts() {
        guard let windowProvider else {
            windowCountsByBundleIdentifier = [:]
            return
        }
        var counts: [String: Int] = [:]
        for bundleId in runningBundleIdentifiers {
            let count = windowProvider.windowCount(for: bundleId)
            if count > 0 {
                counts[bundleId] = count
            }
        }
        windowCountsByBundleIdentifier = counts
    }

    func reloadItems() {
        reloadItems(preserveSelection: false)
    }

    private func reloadItems(preserveSelection: Bool) {
        allItems = LauncherAppCache.shared.cachedItems()
        if case .appList = mode {
            updateRows(preserveSelection: preserveSelection)
        }
    }

    func requestSearchFieldFocus() {
        focusSearchFieldToken &+= 1
    }

    func moveSelection(by delta: Int) {
        guard !rows.isEmpty else {
            selectedRowID = nil
            return
        }

        let currentIndex = rows.firstIndex { $0.id == selectedRowID } ?? 0
        let nextIndex = min(max(0, currentIndex + delta), rows.count - 1)
        selectedRowID = rows[nextIndex].id
    }

    private func selectedRow() -> LauncherRow? {
        rows.first { $0.id == selectedRowID }
    }

    /// Returns the selected row for activation, recorded as the pick for what is typed.
    func recordAndGetSelectedRow() -> LauncherRow? {
        guard let row = selectedRow() else { return nil }
        recordPick(of: row)
        return row
    }

    /// Records `row` as the pick for what is typed, if anything is.
    private func recordPick(of row: LauncherRow) {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            usageStore.recordSelection(query: trimmedQuery, pick: row.pick)
        }
    }

    private func updateRows(preserveSelection: Bool) {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousSelection = preserveSelection ? selectedRowID : nil

        if trimmedQuery.isEmpty {
            // Nothing typed: the launch items alone, by recency then alphabetical
            searchableWindowRows = nil
            rows = allItems
                .map { item in (item: item, recencyRank: recencyRank(of: item)) }
                .sorted { lhs, rhs in
                    if lhs.recencyRank != rhs.recencyRank { return lhs.recencyRank < rhs.recencyRank }
                    return lhs.item.displayName.localizedCaseInsensitiveCompare(rhs.item.displayName) == .orderedAscending
                }
                .map { .item($0.item) }
        } else {
            let windowRows = searchableWindowRows ?? loadWindowRows()
            searchableWindowRows = windowRows
            // Rows that rank the same keep this order: launch items alphabetically, then windows.
            rows = LauncherRowRanking.rank(
                allItems.map(LauncherRow.item) + windowRows,
                query: trimmedQuery,
                picks: usageStore.picks(forQuery: trimmedQuery),
                openWindowIds: windowProvider?.openWindowIds() ?? [],
                recencyRank: recencyRank(of:)
            )
        }

        if let previousSelection, rows.contains(where: { $0.id == previousSelection }) {
            selectedRowID = previousSelection
        } else {
            selectedRowID = rows.first?.id
        }
    }

    /// How recently the item's app was used: 0 for the most recent.
    private func recencyRank(of item: LaunchItem) -> Int {
        let bundleId = ApplicationIdentity.bundleIdentifier(forApplicationURL: item.url) ?? ""
        return usageStore.recencyRank(bundleIdentifier: bundleId)
    }

    /// Every app's windows as main-list rows, in the order a window list shows them. Each row's
    /// app is found, by where it runs from, among the launch items; an app the list lacks gets
    /// an item of its own. A window titled just as its app is left out: its row would only
    /// repeat the app's.
    private func loadWindowRows() -> [LauncherRow] {
        let windows = windowProvider?.windowsForAllApps() ?? []
        // Items hold their URL resolved (see `LaunchItemBuilder`), so its path is their key.
        let listedItems = Dictionary(allItems.map { ($0.url.path, $0) }, uniquingKeysWith: { first, _ in first })
        var apps: [pid_t: (name: String?, item: LaunchItem)] = [:]
        return sortWindowsNotInZoneFirst(windows).compactMap { window in
            if apps[window.pid] == nil,
               let runningApp = NSRunningApplication(processIdentifier: window.pid),
               let url = runningApp.bundleURL ?? runningApp.executableURL,
               let item = listedItems[LaunchItemUsageStore.normalizedItemKey(for: url)]
                   ?? LaunchItemBuilder.makeItem(for: url, skipIcon: true) {
                apps[window.pid] = (runningApp.localizedName, item)
            }
            guard let app = apps[window.pid], window.title != app.name, window.title != app.item.displayName else {
                return nil
            }
            return .window(window, app: app.item)
        }
    }

    // MARK: - Window Navigation

    func enterWindowMode() {
        guard case .item(let item)? = selectedRow(),
              item.kind == .application,
              let bundleId = ApplicationIdentity.bundleIdentifier(forApplicationURL: item.url) else { return }

        // Only allow drill-down for running apps
        guard runningBundleIdentifiers.contains(bundleId) else { return }

        // Record selection for the app (drill-down counts as activation per spec)
        recordPick(of: .item(item))

        // Get windows from Zonogy's tracking (allow drilling into any running app)
        let windows = windowProvider?.windowsForApp(bundleIdentifier: bundleId) ?? []

        savedAppQuery = query
        mode = .windowList(bundleIdentifier: bundleId, appName: item.displayName)
        windowModeAppIcon = item.icon ?? LauncherAppCache.shared.icon(for: item.url)
        windowItems = sortWindowsNotInZoneFirst(windows)
        query = ""
        updateFilteredWindowItems()
    }

    func exitWindowMode() {
        guard case .windowList = mode else { return }
        mode = .appList
        windowModeAppIcon = nil
        windowItems = []
        filteredWindowItems = []
        selectedWindowId = nil
        query = savedAppQuery
        savedAppQuery = ""
    }

    private func updateFilteredWindowItems() {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmedQuery.isEmpty {
            filteredWindowItems = windowItems
        } else {
            let matchedItems: [(index: Int, item: LauncherWindowItem, matchScore: Double)] = windowItems
                .enumerated()
                .compactMap { index, item in
                    let result = SubsequenceMatcher.scoreMatch(query: trimmedQuery, candidate: item.title)
                    guard result.isMatch else { return nil }
                    let weightedMatchScore = result.score * result.score
                    return (index: index, item: item, matchScore: weightedMatchScore)
                }

            let sorted = matchedItems
                .sorted { lhs, rhs in
                    if lhs.matchScore != rhs.matchScore { return lhs.matchScore > rhs.matchScore }
                    return lhs.index < rhs.index
                }
                .map(\.item)
            filteredWindowItems = sortWindowsNotInZoneFirst(sorted)
        }

        selectedWindowId = filteredWindowItems.first?.id
    }

    func moveWindowSelection(by delta: Int) {
        // Handle header selection (selectedWindowId == nil means header is selected)
        if selectedWindowId == nil {
            if delta > 0, let firstWindow = filteredWindowItems.first {
                // Moving down from header: select first window
                selectedWindowId = firstWindow.id
            }
            // Moving up from header: stay on header (do nothing)
            return
        }

        guard !filteredWindowItems.isEmpty else {
            selectedWindowId = nil
            return
        }

        let currentIndex = filteredWindowItems.firstIndex { $0.id == selectedWindowId } ?? 0

        if delta < 0 && currentIndex == 0 {
            // Moving up from first window: select header
            selectedWindowId = nil
            return
        }

        let nextIndex = min(max(0, currentIndex + delta), filteredWindowItems.count - 1)
        selectedWindowId = filteredWindowItems[nextIndex].id
    }

    /// Returns the selected window item
    func selectedWindowItem() -> LauncherWindowItem? {
        guard let id = selectedWindowId else { return nil }
        return filteredWindowItems.first { $0.id == id }
    }

    /// Returns the bundle identifier when in window mode (for activating the app header)
    func windowModeBundleIdentifier() -> String? {
        guard case .windowList(let bundleId, _) = mode else { return nil }
        return bundleId
    }

    /// Reorders windows: not-in-zone first, then in-zone, preserving relative order within each group
    private func sortWindowsNotInZoneFirst(_ windows: [LauncherWindowItem]) -> [LauncherWindowItem] {
        windows.filter { !$0.isPlacedInZone } + windows.filter { $0.isPlacedInZone }
    }

}
