import Foundation
import AppKit

/// Opens HTTP(S) links in a fresh window of the user's default browser, or the usual way (often a tab) when it can't.
final class BrowserLaunchController {
    private let workspace = NSWorkspace.shared
    private let automationQueue = DispatchQueue(label: "com.zonogy.browser-automation", qos: .userInitiated)

    private static let safariBundleId = "com.apple.Safari"
    private static let chromeBundleId = "com.google.Chrome"
    private static let edgeBundleId = "com.microsoft.edgemac"
    private static let firefoxBundleId = "org.mozilla.firefox"

    /// Returns false when opening failed outright. A scripted browser's request is only queued here, so
    /// it returns true, and a later failure is logged where the script runs.
    func openNewWindow(with url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            Logger.debug("Browser launch requested for non-web URL \(private: url.absoluteString)")
            return workspace.open(url)
        }

        guard let defaultBundleId = BrowserLaunchController.defaultBrowserBundleIdentifier() else {
            Logger.debug("Unable to resolve default browser bundle; falling back to NSWorkspace open")
            return workspace.open(url)
        }

        let escapedURL = appleScriptEscaped(url.absoluteString)

        let script: String
        switch defaultBundleId {
        case Self.safariBundleId:
            script = safariScript(escapedURL: escapedURL)
        case Self.chromeBundleId, Self.edgeBundleId:
            script = chromiumScript(bundleId: defaultBundleId, escapedURL: escapedURL)
        case Self.firefoxBundleId:
            return launchFirefoxNewWindow(url: url)
        default:
            Logger.debug("Default browser \(defaultBundleId) not explicitly supported; using NSWorkspace open")
            return workspace.open(url)
        }
        runInBackground(script: script, browser: defaultBundleId, fallingBackTo: url)
        return true
    }

    /// Runs a browser's new-window script on the automation queue: on the main thread, Zonogy would
    /// wait while the browser launches or hangs, and while macOS asks for Automation access. If the
    /// script fails (that access denied, say), the link opens the usual way instead: in an existing
    /// window beats not at all.
    private func runInBackground(script source: String, browser bundleId: String, fallingBackTo url: URL) {
        automationQueue.async { [workspace] in
            if !self.runAppleScript(source: source) {
                Logger.debug("\(bundleId) automation failed; falling back to NSWorkspace open")
                if !workspace.open(url) {
                    Logger.error("Failed to open web link \(private: url.absoluteString)")
                }
            }
        }
    }

    private func safariScript(escapedURL: String) -> String {
        """
        tell application id "\(Self.safariBundleId)"
            activate
            set newDocument to make new document
            ignoring application responses
                set URL of newDocument to "\(escapedURL)"
            end ignoring
        end tell
        """
    }

    private func chromiumScript(bundleId: String, escapedURL: String) -> String {
        """
        tell application id "\(bundleId)"
            activate
            set newWindow to make new window
            tell newWindow's active tab to set URL to "\(escapedURL)"
        end tell
        """
    }

    private func launchFirefoxNewWindow(url: URL) -> Bool {
        guard
            let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.firefoxBundleId),
            let executableURL = firefoxExecutableURL(from: appURL)
        else {
            Logger.debug("Firefox application URL not found; falling back to NSWorkspace open")
            return workspace.open(url)
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["-new-window", url.absoluteString]

        do {
            try process.run()
            return true
        } catch {
            Logger.error("Failed to launch Firefox binary: \(error.localizedDescription)")
            return workspace.open(url)
        }
    }

    private func firefoxExecutableURL(from appURL: URL) -> URL? {
        let executableURL = appURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent("firefox", isDirectory: false)
        if FileManager.default.isExecutableFile(atPath: executableURL.path) {
            return executableURL
        }
        return nil
    }

    private func runAppleScript(source: String) -> Bool {
        guard let script = NSAppleScript(source: source) else {
            Logger.error("Failed to compile AppleScript for browser automation")
            return false
        }

        var errorDict: NSDictionary?
        script.executeAndReturnError(&errorDict)
        if let errorDict {
            // The error's message can quote the script, and with it the link.
            let number = errorDict[NSAppleScript.errorNumber] ?? "unknown"
            Logger.error("AppleScript execution failed with error \(number): \(private: errorDict.description)")
            return false
        }
        return true
    }

    private func appleScriptEscaped(_ value: String) -> String {
        var escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
        escaped = escaped.replacingOccurrences(of: "\"", with: "\\\"")
        return escaped
    }

    private static func defaultBrowserBundleIdentifier() -> String? {
        guard
            let testURL = URL(string: "http://example.com"),
            let applicationURL = NSWorkspace.shared.urlForApplication(toOpen: testURL),
            let identifier = ApplicationIdentity.bundleIdentifier(forApplicationURL: applicationURL)
        else {
            return nil
        }
        return identifier
    }
}
