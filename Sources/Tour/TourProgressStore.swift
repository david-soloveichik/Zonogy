/// What the tour remembers between launches: that it has been shown, so its Welcome chapter opens by itself
/// only once, and that it shows its Permissions page, so that a restart reopens it there.
import Foundation

enum TourProgressStore {
    static var hasBeenShown: Bool {
        get { UserDefaults.standard.bool(forKey: UserDefaultsKeys.tourShown) }
        set { UserDefaults.standard.set(newValue, forKey: UserDefaultsKeys.tourShown) }
    }

    /// Whether the tour shows its Permissions page. Granting a permission there restarts Zonogy: it restarts
    /// itself once Accessibility is granted, and System Settings offers to quit and reopen it once Screen
    /// Recording is.
    static var reopensAtPermissions: Bool {
        get { UserDefaults.standard.bool(forKey: UserDefaultsKeys.tourReopensAtPermissions) }
        set { UserDefaults.standard.set(newValue, forKey: UserDefaultsKeys.tourReopensAtPermissions) }
    }
}
