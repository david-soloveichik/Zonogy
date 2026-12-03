import Foundation

/// Guardrail tests for Debug preference defaults and persistence.
enum DebugPreferencesStoreTests {
    static func run() {
        let boolPreferences: [(name: String, key: String, load: () -> Bool, save: (Bool) -> Void)] = [
            (
                "save the log to a file",
                UserDefaultsKeys.logFileEnabled,
                DebugPreferencesStore.loadLogFileEnabled,
                DebugPreferencesStore.saveLogFileEnabled
            ),
            (
                "include window titles and file names in the log",
                UserDefaultsKeys.privateValueLoggingEnabled,
                DebugPreferencesStore.loadPrivateValueLoggingEnabled,
                DebugPreferencesStore.savePrivateValueLoggingEnabled
            ),
            (
                "disable native tab handling",
                UserDefaultsKeys.disableNativeTabHandling,
                DebugPreferencesStore.loadDisableNativeTabHandling,
                DebugPreferencesStore.saveDisableNativeTabHandling
            ),
            (
                "show placeholder pass-through holes",
                UserDefaultsKeys.showPlaceholderPassThroughHoles,
                DebugPreferencesStore.loadShowPlaceholderPassThroughHoles,
                DebugPreferencesStore.saveShowPlaceholderPassThroughHoles
            )
        ]

        let defaults = UserDefaults.standard
        for preference in boolPreferences {
            let previousValue = defaults.object(forKey: preference.key)
            defer {
                if let previousValue {
                    defaults.set(previousValue, forKey: preference.key)
                } else {
                    defaults.removeObject(forKey: preference.key)
                }
            }

            defaults.removeObject(forKey: preference.key)
            check(
                !preference.load(),
                "\(preference.name) should default to off when unset"
            )

            preference.save(true)
            check(
                preference.load(),
                "saved \(preference.name) preference should round-trip true"
            )

            preference.save(false)
            check(
                !preference.load(),
                "saved \(preference.name) preference should round-trip false"
            )
        }
    }
}
