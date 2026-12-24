/// Shared Zonogy version formatting for UI and logs.
import Foundation

enum AppVersion {
    /// Marketing version shown to users, e.g. "1.0" (or a pre-release like "1.0-beta.1"). Only the packaged
    /// app has one: `swift build` runs have no app bundle.
    private static var marketingVersion: String {
        infoString("CFBundleShortVersionString") ?? "development build"
    }

    /// Short git hash like "ef8f4d6", which scripts/build.sh stamps into the app bundle's Info.plist.
    private static var gitHash: String? {
        infoString("ZonogyGitHash")
    }

    /// Build number like "805": the commit count, stamped along with the hash. Without a hash, Info.plist
    /// has only a placeholder.
    private static var buildNumber: String? {
        gitHash == nil ? nil : infoString("CFBundleVersion")
    }

    /// "Version 1.0 (805 · ef8f4d6)" for the About panel.
    static var aboutDisplayString: String {
        displayString(prefix: "Version", details: buildNumber, gitHash)
    }

    /// "Zonogy Window Manager 1.0 (805 · ef8f4d6)" for the General tab and logs.
    static var preferencesDisplayString: String {
        displayString(prefix: "Zonogy Window Manager", details: buildNumber, gitHash)
    }

    /// "Zonogy 1.0 (805)" for the menu bar's inactive title item. The About panel has the git hash.
    static var menuBarDisplayString: String {
        displayString(prefix: "Zonogy", details: buildNumber)
    }

    /// Joins a prefix with the marketing version and, in parentheses, the build details there are.
    private static func displayString(prefix: String, details: String?...) -> String {
        let base = "\(prefix) \(marketingVersion)"
        let details = details.compactMap { $0 }
        return details.isEmpty ? base : "\(base) (\(details.joined(separator: " · ")))"
    }

    /// Reads an Info.plist string, treating missing or blank values as absent.
    private static func infoString(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
