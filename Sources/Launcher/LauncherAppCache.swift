/// Shared in-memory cache for launcher applications with lazy icon loading.

import AppKit
import Foundation
import OSLog

extension Notification.Name {
    /// Posted after every scan, the startup one included, so an open Launcher or Exceptions pane refreshes.
    static let launcherAppCacheDidLoad = Notification.Name("LauncherAppCacheDidLoad")
}

@MainActor
final class LauncherAppCache {
    static let shared = LauncherAppCache()

    private var items: [LaunchItem] = []
    /// The URL of every application the last scan found, ignored ones included, by bundle identifier.
    /// Preferences → Exceptions matches its bundle identifier patterns against these.
    private(set) var installedApplications: [String: URL] = [:]
    private var iconCache: [URL: NSImage] = [:]
    private var isLoaded = false
    private let appProvider = DefaultAppProvider()
    /// The exceptions of the last config.json that decoded, which leaves out ignored apps. As for
    /// window management, one that fails to decode leaves them in effect.
    private var exceptionPolicy = Configuration.withoutUserConfig.applicationExceptionPolicy

    private init() {}

    /// Pre-loads the application list at startup (without icons for speed).
    func preload() async {
        guard !isLoaded else { return }

        let signpostState = ZonogySignposts.pointsOfInterest.beginInterval("LauncherAppCachePreload")
        defer {
            ZonogySignposts.pointsOfInterest.endInterval(
                "LauncherAppCachePreload",
                signpostState,
                "items=\(self.items.count)"
            )
        }

        let ignoredCount = await loadItems()
        Logger.debug("LauncherAppCache: Preloaded \(items.count) items (filtered \(ignoredCount) ignored)")
    }

    /// Reloads the application list and clears the icon cache.
    /// Also reloads launcher-config.json for alias changes.
    func reload() async {
        let signpostState = ZonogySignposts.pointsOfInterest.beginInterval("LauncherAppCacheReload")
        defer {
            ZonogySignposts.pointsOfInterest.endInterval(
                "LauncherAppCacheReload",
                signpostState,
                "items=\(self.items.count)"
            )
        }

        iconCache.removeAll()
        await loadItems()
        Logger.debug("LauncherAppCache: Reloaded \(items.count) items, icon cache cleared")
    }

    /// Returns the cached items (empty if not yet loaded).
    func cachedItems() -> [LaunchItem] {
        return items
    }

    /// Lazily loads and caches the icon for the given URL.
    func icon(for url: URL) -> NSImage? {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()

        if let cached = iconCache[resolved] {
            return cached
        }

        let icon = NSWorkspace.shared.icon(forFile: resolved.path)
        iconCache[resolved] = icon
        return icon
    }

    // MARK: - Private

    /// Scans for applications and rebuilds the items, leaving out ignored apps.
    /// Returns how many apps were left out.
    @discardableResult
    private func loadItems() async -> Int {
        if let configuration = Configuration.load() {
            exceptionPolicy = configuration.applicationExceptionPolicy
        }
        let apps = await appProvider.discoverApplications(skipIcons: true)

        var installed: [String: URL] = [:]
        var shownApps: [LaunchItem] = []
        for app in apps {
            if let bundleId = ApplicationIdentity.bundleIdentifier(forApplicationURL: app.url) {
                installed[bundleId] = installed[bundleId] ?? app.url
                if exceptionPolicy.ignoresApplication(forBundleIdentifier: bundleId) { continue }
            }
            shownApps.append(app)
        }
        installedApplications = installed

        let combined = merge(apps: shownApps, configEntries: LauncherConfigurationStore.loadEntries())
        items = combined.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        isLoaded = true
        NotificationCenter.default.post(name: .launcherAppCacheDidLoad, object: nil)
        return apps.count - shownApps.count
    }

    private func merge(apps: [LaunchItem], configEntries: [LauncherConfigurationStore.Entry]) -> [LaunchItem] {
        var aliasByPath: [String: String] = [:]
        aliasByPath.reserveCapacity(configEntries.count)
        for entry in configEntries {
            guard let alias = entry.alias, !alias.isEmpty else { continue }
            aliasByPath[normalizedPath(for: entry.url)] = alias
        }

        let appPaths = Set(apps.map { normalizedPath(for: $0.url) })
        let appsWithAliases = apps.map { item in
            let key = normalizedPath(for: item.url)
            guard let alias = aliasByPath[key], !alias.isEmpty else { return item }
            return LaunchItem(url: item.url, displayName: item.displayName, icon: item.icon, kind: item.kind, alias: alias)
        }

        var extras: [LaunchItem] = []
        for entry in configEntries {
            let key = normalizedPath(for: entry.url)
            guard !appPaths.contains(key) else { continue }
            if let item = LaunchItemBuilder.makeItem(for: entry.url, alias: entry.alias, skipIcon: true) {
                extras.append(item)
            }
        }

        return appsWithAliases + extras
    }

    private func normalizedPath(for url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
