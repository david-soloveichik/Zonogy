/// AppController extension for menu bar integration
import Foundation
import AppKit

extension AppController {
    internal func reloadLauncherItems() {
        Task {
            await LauncherAppCache.shared.reload()
        }
    }

    // MARK: - MenuBarManagerDelegate

    func menuBarManagerDidRequestQuit() {
        Logger.debug("Quit requested from menu bar - terminating application")
        NSApplication.shared.terminate(nil)
    }

    func menuBarManagerDidRequestPreferences() {
        showPreferences()
    }

    internal func showPreferences() {
        // Opening Preferences picks up any out-of-band edits to config.json /
        // launcher-config.json so the running app reflects the current on-disk
        // configuration (exceptions, ignored bundles, launcher items/aliases).
        reloadConfiguration()
        // Close Launcher if open to avoid overlap with Preferences window
        dismissLauncherIfActive()
        PreferencesWindowController.shared.showWindow()
    }

    func menuBarManagerDidRequestInspectFrontmostWindow() {
        inspectFrontmostWindow()
    }

    func menuBarManagerDidRequestTour() {
        // Close Launcher if open to avoid overlap with the tour window
        dismissLauncherIfActive()
        TourWindowController.shared.show()
    }

    func menuBarManagerDidRequestAbout() {
        // Close Launcher if open to avoid overlap with the About panel
        dismissLauncherIfActive()
        AboutPanel.show()
    }

    func menuBarManagerDidRequestSaveSnapshot() {
        saveWinShotSnapshot()
    }

    func menuBarManagerIsWinShotEnabled() -> Bool {
        isWinShotEnabled
    }

    func menuBarManagerDidRequestClearAllSnapshots() {
        winShotManager.clearAllSnapshots()
        // Reflect the now-empty state in an open chooser (it closes itself when empty).
        if let screenId = winShotChooserController.currentScreenId {
            refreshWinShotChooserIfNeeded(for: screenId)
        }
    }
}
