import Foundation
import AppKit

/// Determines which running applications Zonogy is allowed to manage.
extension AppController {
    /// Whether Zonogy manages the application's windows, following `policy` in place of the
    /// current exceptions when given (see `applyExceptionChanges`).
    internal func shouldManage(
        application: NSRunningApplication,
        visibleBundleIds: Set<String>? = nil,
        policy: ApplicationExceptionPolicy? = nil,
        logRejection: Bool = false
    ) -> Bool {
        let policy = policy ?? configuration.applicationExceptionPolicy
        let appDescription = "\(application.localizedName ?? "Unknown") (pid \(application.processIdentifier), bundle \(application.bundleIdentifier ?? "nil"))"

        guard !application.isTerminated else {
            if logRejection { Logger.debug("shouldManage: rejecting \(appDescription) - application is terminated") }
            return false
        }
        if application.processIdentifier == getpid() {
            if logRejection { Logger.debug("shouldManage: rejecting \(appDescription) - same PID as Zonogy") }
            return false
        }

        guard let bundleId = policy.bundleIdentifier(of: application) else {
            let processName = application.executableURL?.lastPathComponent ?? "unknown"
            if logRejection { Logger.debug("shouldManage: rejecting \(appDescription) - no bundle identifier (process '\(processName)' not in deriveBundleIdFromPathForProcesses or no bundle found in path)") }
            return false
        }

        if let visibleBundleIds = visibleBundleIds,
           !visibleBundleIds.contains(bundleId) {
            if logRejection { Logger.debug("shouldManage: rejecting \(appDescription) - not in visible bundle IDs") }
            return false
        }
        if policy.ignoresApplication(forBundleIdentifier: bundleId) {
            if logRejection { Logger.debug("shouldManage: rejecting \(appDescription) - in ignored bundle identifiers") }
            return false
        }
        if application.activationPolicy != .regular &&
            !policy.ignoresActivationPolicy(forBundleIdentifier: bundleId) {
            if logRejection { Logger.debug("shouldManage: rejecting \(appDescription) - activationPolicy is \(application.activationPolicy.rawValue), not .regular") }
            return false
        }
        if isXpcOrHelperProcess(application) {
            if logRejection { Logger.debug("shouldManage: rejecting \(appDescription) - is XPC or helper process") }
            return false
        }
        return true
    }

    internal func bundleIdsWithVisibleWindows() -> Set<String> {
        // Use .excludeDesktopElements without .optionOnScreenOnly to include minimized windows
        // This allows us to track apps that only have minimized windows for the launcher
        guard let windowInfoList = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        var bundleIds: Set<String> = []
        for info in windowInfoList {
            guard let ownerPid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let app = NSRunningApplication(processIdentifier: ownerPid),
                  let bundleId = configuration.applicationExceptionPolicy.bundleIdentifier(of: app) else {
                continue
            }
            bundleIds.insert(bundleId)
        }
        return bundleIds
    }

    internal func isXpcOrHelperProcess(_ application: NSRunningApplication) -> Bool {
        guard let url = application.bundleURL else {
            return false
        }

        let path = url.path
        return path.hasSuffix(".xpc") ||
            path.contains("/Contents/XPCServices/") ||
            path.contains(".xpc/")
    }
}
