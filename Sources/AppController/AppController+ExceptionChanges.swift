/// Reloads the exceptions from config.json and applies their changes to the running applications
/// at once, rather than when Zonogy next checks each application or window.
import AppKit

extension AppController {
    /// Reloads config.json's exceptions, ignored apps, and deriveBundleIdFromPathForProcesses, and
    /// applies what changed (see `applyExceptionChanges`). As at launch, a missing config.json is
    /// created from the bundled defaults. One that fails to decode, as a file being edited can for a
    /// moment, leaves the exceptions in effect: applying none would let go of the windows they allow.
    /// Returns false then.
    @discardableResult
    internal func reloadExceptionPolicy() -> Bool {
        ExceptionsConfigurationStore.ensureConfigExists()
        guard let loaded = Configuration.load() else {
            Logger.error("Keeping the exceptions in effect: config.json fails to decode")
            return false
        }
        let previousPolicy = configuration.applicationExceptionPolicy
        configuration = loaded
        windowController.applicationExceptionPolicy = configuration.applicationExceptionPolicy
        Logger.debug("Reloaded configuration")
        applyExceptionChanges(since: previousPolicy)
        return true
    }

    /// Stops managing what the exceptions no longer let Zonogy manage: an application that passed
    /// the application checks with `previousPolicy` and fails them now, or that is newly ignored, as
    /// if it quit, and a window that the change of its application's rule makes fail a management
    /// criterion (see `WindowManagementCriteria.failedByChange`).
    /// Those windows stay where they are, and the Launcher doesn't open for the zones they leave.
    /// Windows the change lets Zonogy manage are captured when Zonogy next checks their application,
    /// as when it activates.
    /// After any change, the full-screen state is read again, following the full-screen exception
    /// and the applications Zonogy manages now, and the zones sync, applying exceptions such as
    /// doNotResizeWidth to the windows that stay.
    private func applyExceptionChanges(since previousPolicy: ApplicationExceptionPolicy) {
        let policy = configuration.applicationExceptionPolicy
        var unmanagedPids: [pid_t] = []
        var releasedWindows: [ManagedWindow] = []
        var changed = false
        for application in NSWorkspace.shared.runningApplications {
            let pid = application.processIdentifier
            let wasManaged = shouldManage(application: application, policy: previousPolicy)
            let isManaged = shouldManage(application: application)
            changed = changed || wasManaged != isManaged
            // Ignoring an application drops it even when it already failed another check (by
            // turning into an accessory one, say): Zonogy may still manage its windows or keep
            // a display paused for its full-screen window.
            if !isManaged, wasManaged || (policy.ignores(application) && !previousPolicy.ignores(application)) {
                changed = true
                Logger.debug(
                    "Exception change: no longer managing \(application.localizedName ?? "Unknown") (pid \(pid), bundle \(application.bundleIdentifier ?? "nil"))"
                )
                unmanagedPids.append(pid)
                continue
            }
            let rule = policy.rule(for: application)
            let previousRule = previousPolicy.rule(for: application)
            guard rule != previousRule else {
                continue
            }
            changed = true
            releasedWindows += windowController.allWindows.filter {
                $0.backing.pid == pid && windowController.exceptionChangeFailsCriteria($0, from: previousRule, to: rule)
            }
        }
        guard changed else {
            return
        }

        withLauncherAutoShowSuppressed {
            // Pause changes wait for the rescan: a display whose full-screen window is let go of
            // but found again stays paused, and the recovery of a pause that ends finds none of
            // these windows to place.
            holdingFullScreenPauseChanges {
                releasedWindows.forEach(windowController.removeWindow)
                let releasedWindowIds = releasedWindows.map(\.windowId)
                    + unmanagedPids.flatMap { stopManagingApplication(pid: $0, reason: "exception-change") }
                handleDestroyedWindows(releasedWindowIds, reason: "exception-change", retarget: true, shouldSync: false)
                scanAllWindowsForFullScreenState()
            }
            syncWindowsToZones()
        }
    }
}
