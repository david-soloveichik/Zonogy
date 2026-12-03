import Foundation

/// Guardrail tests for DockMenus targeting preference defaults and persistence.
enum DockMenusBehaviorPreferencesStoreTests {
    static func run() {
        let defaults = UserDefaults.standard
        let key = UserDefaultsKeys.dockMenusTargetsZoneWithActiveWindow
        let previousValue = defaults.object(forKey: key)
        defer {
            if let previousValue {
                defaults.set(previousValue, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }

        defaults.removeObject(forKey: key)
        check(
            !DockMenusBehaviorPreferencesStore.loadTargetsZoneWithActiveWindow(),
            "DockMenus targeting should default to disabled when unset"
        )

        DockMenusBehaviorPreferencesStore.saveTargetsZoneWithActiveWindow(true)
        check(
            DockMenusBehaviorPreferencesStore.loadTargetsZoneWithActiveWindow(),
            "saved DockMenus targeting preference should round-trip true"
        )

        DockMenusBehaviorPreferencesStore.saveTargetsZoneWithActiveWindow(false)
        check(
            !DockMenusBehaviorPreferencesStore.loadTargetsZoneWithActiveWindow(),
            "saved DockMenus targeting preference should round-trip false"
        )
    }
}
