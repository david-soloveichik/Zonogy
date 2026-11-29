/// Runs Sparkle, which reads the update feed published with each GitHub release and installs an
/// update once the user approves it. Alerts from scheduled checks don't take focus; the menu bar
/// item advertises the pending update instead.

import AppKit
import Sparkle

final class SoftwareUpdater: NSObject {
    /// Called with the version of the update Sparkle is presenting, then with nil when that session ends.
    var onPresentedUpdateChange: ((String?) -> Void)?

    /// Set just before Sparkle quits Zonogy to install an update and relaunch it.
    private(set) var isRelaunchingForUpdate = false

    /// Nil before `start()`, and in unbundled runs (`swift run`), which lack the bundle's feed URL and key.
    private var controller: SPUStandardUpdaterController?

    var isAvailable: Bool { controller != nil }

    /// Starts Sparkle's scheduled checks (daily while automatic checks are on).
    func start() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
    }

    /// False while Sparkle downloads in the background, when it cannot start a check.
    var canCheckForUpdates: Bool { controller?.updater.canCheckForUpdates ?? false }

    /// Checks now, or brings forward an update alert that is already open.
    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    /// Sparkle persists this in Zonogy's user defaults.
    var automaticallyChecksForUpdates: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    private static let sparkleBundle = Bundle(for: SPUUpdater.self)

    /// Whether `window` is one of Sparkle's (the update alert or its progress window).
    static func ownsWindow(_ window: NSWindow) -> Bool {
        guard let controller = window.windowController else { return false }
        return Bundle(for: type(of: controller)) == sparkleBundle
    }
}

extension SoftwareUpdater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        Logger.debug("Software update: version \(item.displayVersionString) available")
    }

    /// Also reports a check that found no update.
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        Logger.debug("Software update: check ended: \(error.localizedDescription)")
    }

    /// The relaunched Zonogy resumes the Dock patch, so quitting keeps it (see `shutdownInstantMinimize`).
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        Logger.debug("Software update: relaunching to finish installing")
        isRelaunchingForUpdate = true
    }
}

extension SoftwareUpdater: SPUStandardUserDriverDelegate {
    /// Zonogy has no Dock icon, so Sparkle shows a scheduled alert behind other windows unless
    /// Zonogy launched recently; the menu bar item is the reminder.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        onPresentedUpdateChange?(update.displayVersionString)
    }

    /// Sparkle ends a session this way only when it aborts, so a relaunch announced earlier
    /// (say, before the installer failed) is no longer coming.
    func standardUserDriverWillFinishUpdateSession() {
        isRelaunchingForUpdate = false
        onPresentedUpdateChange?(nil)
    }
}
