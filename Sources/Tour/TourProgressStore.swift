/// Welcome opens on first launch. A restart while granting a permission reopens that permission's chapter.
import Foundation

enum TourProgressStore {
    static var chapterAtLaunch: TourChapter? {
        let defaults = UserDefaults.standard
        if let name = defaults.string(forKey: UserDefaultsKeys.tourPermissionChapter) {
            return TourChapter(rawValue: name)
        }
        return defaults.bool(forKey: UserDefaultsKeys.tourShown) ? nil : .welcome
    }

    /// Remember the chapter only if its permission was missing when the page opened. By the time
    /// Zonogy restarts after a grant, the permission may already be in effect. Other pages pass nil.
    static func record(_ chapter: TourChapter, permissionGranted: Bool?) {
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: UserDefaultsKeys.tourShown)
        defaults.set(permissionGranted == false ? chapter.rawValue : nil, forKey: UserDefaultsKeys.tourPermissionChapter)
    }

    static func clearPendingRestart() {
        UserDefaults.standard.removeObject(forKey: UserDefaultsKeys.tourPermissionChapter)
    }
}
