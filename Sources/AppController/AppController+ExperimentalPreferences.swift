/// Applies experimental preferences and publishes their runtime status to Preferences.
import Foundation

extension Notification.Name {
    static let dockPatchStatusChanged = Notification.Name("Zonogy.dockPatchStatusChanged")
}

extension AppController {
    internal func startDockPatch() {
        dockPatchController.onChange = { [weak self] in
            NotificationCenter.default.post(name: .dockPatchStatusChanged, object: nil)
            if self?.dockPatchController.isActive == true {
                self?.tilingLayerDockPatchActivated()
            }
        }
        dockPatchController.setAnimationsDisabled(ExperimentalPreferencesStore.loadAnimationsDisabled())
        dockPatchController.start(enabled: ExperimentalPreferencesStore.loadDockPatchEnabled())
        // Recovery can discover an active patch even if the checkbox preference was lost.
        ExperimentalPreferencesStore.saveDockPatchEnabled(dockPatchController.isEnabled)
    }

    internal func setDockPatchEnabledFromSettings(_ enabled: Bool) {
        ExperimentalPreferencesStore.saveDockPatchEnabled(enabled)
        Logger.debug("Experimental: patch Dock=\(enabled)")
        if !enabled {
            // Turning the patch off restarts Dock, which ends its command server.
            shutdownTilingLayer()
        }
        dockPatchController.setEnabled(enabled)
    }

    internal func setAnimationsDisabledFromSettings(_ disabled: Bool) {
        ExperimentalPreferencesStore.saveAnimationsDisabled(disabled)
        Logger.debug("Experimental: disable minimize and restore animations=\(disabled)")
        dockPatchController.setAnimationsDisabled(disabled)
    }

    internal func setFloatingOnTopEnabledFromSettings(_ enabled: Bool) {
        ExperimentalPreferencesStore.saveFloatingOnTopEnabled(enabled)
        Logger.debug("Experimental: keep floating zone windows always on top=\(enabled)")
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
    internal func shutdownDockPatch() {
        dockPatchController.shutdown(
            keepingActivePatch: softwareUpdater.isRelaunchingForUpdate
                || ExperimentalPreferencesStore.loadKeepDockPatchAfterQuit())
    }
}
