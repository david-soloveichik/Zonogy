import Foundation

/// Guardrail tests for Sticky Resize preference defaults and persistence.
enum StickyResizePreferencesStoreTests {
    static func run() {
        let defaults = UserDefaults.standard
        let key = UserDefaultsKeys.stickyResizeEnabled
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
            !StickyResizePreferencesStore.loadEnabled(),
            "Sticky Resize should default to disabled when unset"
        )

        StickyResizePreferencesStore.saveEnabled(true)
        check(
            StickyResizePreferencesStore.loadEnabled(),
            "saved Sticky Resize preference should round-trip"
        )

        StickyResizePreferencesStore.saveEnabled(false)
        check(
            !StickyResizePreferencesStore.loadEnabled(),
            "saved false Sticky Resize preference should round-trip"
        )
    }
}
