/// Persists opt-in features shown in Preferences > Experimental. All default to off except disabling
/// animations, which "Patch Dock" did by itself before it had sub-options.
import Foundation

enum ExperimentalPreferencesStore {
    static func loadDockPatchEnabled() -> Bool {
        UserDefaults.standard.bool(forKey: UserDefaultsKeys.dockPatchEnabled)
    }

    static func saveDockPatchEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: UserDefaultsKeys.dockPatchEnabled)
    }

    static func loadAnimationsDisabled() -> Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: UserDefaultsKeys.animationsDisabled) != nil else { return true }
        return defaults.bool(forKey: UserDefaultsKeys.animationsDisabled)
    }

    static func saveAnimationsDisabled(_ disabled: Bool) {
        UserDefaults.standard.set(disabled, forKey: UserDefaultsKeys.animationsDisabled)
    }

    static func loadFloatingOnTopEnabled() -> Bool {
        UserDefaults.standard.bool(forKey: UserDefaultsKeys.floatingOnTopEnabled)
    }

    static func saveFloatingOnTopEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: UserDefaultsKeys.floatingOnTopEnabled)
    }

    static func loadKeepDockPatchAfterQuit() -> Bool {
        UserDefaults.standard.bool(forKey: UserDefaultsKeys.keepDockPatchAfterQuit)
    }

    static func saveKeepDockPatchAfterQuit(_ keep: Bool) {
        UserDefaults.standard.set(keep, forKey: UserDefaultsKeys.keepDockPatchAfterQuit)
    }
}
