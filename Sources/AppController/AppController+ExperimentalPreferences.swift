/// Applies experimental preferences and publishes their runtime status to Preferences.
import Foundation

extension Notification.Name {
    static let instantMinimizeStatusChanged = Notification.Name("Zonogy.instantMinimizeStatusChanged")
}

extension AppController {
    internal func startInstantMinimize() {
        instantMinimizeController.onChange = { [weak self] in
            NotificationCenter.default.post(name: .instantMinimizeStatusChanged, object: nil)
            if self?.instantMinimizeController.isActive == true {
                self?.tilingLayerDockPatchActivated()
            }
        }
        instantMinimizeController.setAnimationsDisabled(ExperimentalPreferencesStore.loadAnimationsDisabled())
        instantMinimizeController.start(enabled: ExperimentalPreferencesStore.loadDockPatchEnabled())
        // Recovery can discover an active patch even if the checkbox preference was lost.
        ExperimentalPreferencesStore.saveDockPatchEnabled(instantMinimizeController.isEnabled)
    }

    internal func setDockPatchEnabledFromSettings(_ enabled: Bool) {
        ExperimentalPreferencesStore.saveDockPatchEnabled(enabled)
        Logger.debug("Experimental: patch Dock=\(enabled)")
        if !enabled {
            // Turning the patch off restarts Dock, which ends its command server.
            shutdownTilingLayer()
        }
        instantMinimizeController.setEnabled(enabled)
    }

    internal func setAnimationsDisabledFromSettings(_ disabled: Bool) {
        ExperimentalPreferencesStore.saveAnimationsDisabled(disabled)
        Logger.debug("Experimental: disable minimize and restore animations=\(disabled)")
        instantMinimizeController.setAnimationsDisabled(disabled)
    }

    internal func setFloatingOnTopEnabledFromSettings(_ enabled: Bool) {
        ExperimentalPreferencesStore.saveFloatingOnTopEnabled(enabled)
        Logger.debug("Experimental: keep floating windows above tiled windows=\(enabled)")
        if enabled {
            reconcileTilingLayer()
        } else {
            shutdownTilingLayer()
        }
    }

    internal func setKeepDockPatchAfterQuitFromSettings(_ keep: Bool) {
        ExperimentalPreferencesStore.saveKeepDockPatchAfterQuit(keep)
        Logger.debug("Experimental: keep Dock patched after quitting=\(keep)")
    }

    /// An update relaunch keeps the patch whatever the setting: the relaunched Zonogy resumes it,
    /// and restarting Dock would unminimize every window.
    internal func shutdownInstantMinimize() {
        instantMinimizeController.shutdown(
            keepingActivePatch: softwareUpdater.isRelaunchingForUpdate
                || ExperimentalPreferencesStore.loadKeepDockPatchAfterQuit())
    }
}
