/// Guardrails for first launch and restarts during the tour's two permission requests.
import Foundation

enum TourProgressStoreTests {
    static func run() {
        let defaults = UserDefaults.standard
        let keys = [UserDefaultsKeys.tourShown, UserDefaultsKeys.tourPermissionChapter]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) }
        }
        keys.forEach { defaults.removeObject(forKey: $0) }

        check(TourProgressStore.chapterAtLaunch == .welcome, "First launch should open Welcome")
        TourProgressStore.record(.welcome, permissionGranted: false)
        check(TourProgressStore.chapterAtLaunch == .welcome, "Accessibility should return to Welcome")
        TourProgressStore.record(.welcome, permissionGranted: true)
        check(TourProgressStore.chapterAtLaunch == nil, "Quitting on Welcome with permission should leave the tour closed")

        TourProgressStore.record(.winShot, permissionGranted: false)
        check(TourProgressStore.chapterAtLaunch == .winShot, "Screen Recording should return to WinShot")
        TourProgressStore.record(.winShot, permissionGranted: true)
        check(TourProgressStore.chapterAtLaunch == nil, "Quitting on WinShot with permission should leave the tour closed")

        TourProgressStore.record(.winShot, permissionGranted: false)
        TourProgressStore.record(.winShot, permissionGranted: nil)
        check(TourProgressStore.chapterAtLaunch == nil, "Leaving a permission page should cancel reopening")

        TourProgressStore.record(.winShot, permissionGranted: false)
        TourProgressStore.clearPendingRestart()
        check(TourProgressStore.chapterAtLaunch == nil, "Closing the tour should cancel reopening")
    }
}
