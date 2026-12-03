import Foundation

/// Guardrail tests for Launcher preference defaults and persistence.
enum LauncherBehaviorPreferencesStoreTests {
    static func run() {
        let defaults = UserDefaults.standard
        let autoShowKey = UserDefaultsKeys.launcherAutoShowForEmptyZones
        let shortcutTargetingKey = UserDefaultsKeys.launcherShortcutTargetsZoneWithActiveWindow
        let previousAutoShowValue = defaults.object(forKey: autoShowKey)
        let previousShortcutTargetingValue = defaults.object(forKey: shortcutTargetingKey)
        defer {
            if let previousAutoShowValue {
                defaults.set(previousAutoShowValue, forKey: autoShowKey)
            } else {
                defaults.removeObject(forKey: autoShowKey)
            }

            if let previousShortcutTargetingValue {
                defaults.set(previousShortcutTargetingValue, forKey: shortcutTargetingKey)
            } else {
                defaults.removeObject(forKey: shortcutTargetingKey)
            }
        }

        defaults.removeObject(forKey: autoShowKey)
        check(
            LauncherBehaviorPreferencesStore.loadAutoShowForEmptyZones(),
            "Launcher auto-show should default to enabled when unset"
        )

        LauncherBehaviorPreferencesStore.saveAutoShowForEmptyZones(false)
        check(
            !LauncherBehaviorPreferencesStore.loadAutoShowForEmptyZones(),
            "saved Launcher auto-show preference should round-trip"
        )

        defaults.removeObject(forKey: shortcutTargetingKey)
        check(
            !LauncherBehaviorPreferencesStore.loadShortcutTargetsZoneWithActiveWindow(),
            "Launcher shortcut targeting should default to disabled when unset"
        )

        LauncherBehaviorPreferencesStore.saveShortcutTargetsZoneWithActiveWindow(true)
        check(
            LauncherBehaviorPreferencesStore.loadShortcutTargetsZoneWithActiveWindow(),
            "saved Launcher shortcut targeting preference should round-trip"
        )

        LauncherBehaviorPreferencesStore.saveShortcutTargetsZoneWithActiveWindow(false)
        check(
            !LauncherBehaviorPreferencesStore.loadShortcutTargetsZoneWithActiveWindow(),
            "saved false Launcher shortcut targeting preference should round-trip"
        )
    }
}
