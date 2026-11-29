/// AppController extension for software updates: connects Sparkle to the menu bar and Preferences.
import Foundation

extension AppController {
    /// Mirrors the update Sparkle is presenting in the menu bar item, then starts Sparkle.
    internal func startSoftwareUpdater() {
        softwareUpdater.onPresentedUpdateChange = { [weak self] version in
            self?.menuBarManager.setAvailableUpdateVersion(version)
        }
        softwareUpdater.start()
    }

    // MARK: - MenuBarManagerDelegate

    func menuBarManagerCanCheckForUpdates() -> Bool {
        softwareUpdater.canCheckForUpdates
    }

    func menuBarManagerDidRequestCheckForUpdates() {
        // Close the Launcher so it does not cover the update alert.
        dismissLauncherIfActive()
        softwareUpdater.checkForUpdates()
    }

    // MARK: - Settings

    var isSoftwareUpdaterAvailable: Bool {
        softwareUpdater.isAvailable
    }

    var isAutomaticUpdateCheckEnabledInSettings: Bool {
        softwareUpdater.automaticallyChecksForUpdates
    }

    func setAutomaticUpdateCheckEnabledFromSettings(_ enabled: Bool) {
        softwareUpdater.automaticallyChecksForUpdates = enabled
        Logger.debug("Automatic update check \(enabled ? "enabled" : "disabled") from settings")
    }
}
