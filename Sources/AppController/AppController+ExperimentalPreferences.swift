/// Applies experimental preferences and publishes their runtime status to Preferences.
import Foundation

extension Notification.Name {
    static let instantMinimizeStatusChanged = Notification.Name("Zonogy.instantMinimizeStatusChanged")
}

extension AppController {
    internal func startInstantMinimize() {
        instantMinimizeController.onChange = {
            NotificationCenter.default.post(name: .instantMinimizeStatusChanged, object: nil)
        }
        instantMinimizeController.start(enabled: ExperimentalPreferencesStore.loadInstantMinimizeEnabled())
        // Recovery can discover an active patch even if the checkbox preference was lost.
        ExperimentalPreferencesStore.saveInstantMinimizeEnabled(instantMinimizeController.isEnabled)
    }

    internal func setInstantMinimizeEnabledFromSettings(_ enabled: Bool) {
        ExperimentalPreferencesStore.saveInstantMinimizeEnabled(enabled)
        Logger.debug("Experimental: disable minimize and restore animations=\(enabled)")
        instantMinimizeController.setEnabled(enabled)
    }

    internal func setInstantMinimizeKeepAfterQuitFromSettings(_ keep: Bool) {
        ExperimentalPreferencesStore.saveInstantMinimizeKeepAfterQuit(keep)
        Logger.debug("Experimental: keep animations disabled after quitting=\(keep)")
    }

    /// An update relaunch keeps the patch whatever the setting: the relaunched Zonogy resumes it,
    /// and restarting Dock would unminimize every window.
    internal func shutdownInstantMinimize() {
        instantMinimizeController.shutdown(
            keepingActivePatch: softwareUpdater.isRelaunchingForUpdate
                || ExperimentalPreferencesStore.loadInstantMinimizeKeepAfterQuit())
    }
}
