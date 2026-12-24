/// Shared Zonogy version formatting for UI and logs.
import Foundation

enum AppVersion {
    /// Marketing version shown to users, e.g. "1.0" (or a pre-release like "1.0-beta.1"). Only the packaged
    /// app has one: `swift build` runs have no app bundle.
    private static let marketingVersion = infoString("CFBundleShortVersionString")

    /// "Version 1.0 (805 · ef8f4d6)" for the About panel.
    static var aboutDisplayString: String {
        marketingVersion == nil ? "Development build" : displayString(prefix: "Version")
    }

    /// "Zonogy Window Manager 1.0 (805 · ef8f4d6)" for the General tab and logs.
    static var preferencesDisplayString: String {
        displayString(prefix: "Zonogy Window Manager")
    }

    /// "Zonogy 1.0 (805)" for the menu bar's inactive title item. The About panel has the git hash.
    static var menuBarDisplayString: String {
        displayString(prefix: "Zonogy", includesHash: false)
    }

    /// Joins a prefix with the marketing version and, in parentheses, the commit count and short git hash
    /// that scripts/build.sh stamps into the app bundle's Info.plist. Without a hash, the build number there
    /// is only a placeholder, so it is left out too.
    private static func displayString(prefix: String, includesHash: Bool = true) -> String {
        let base = "\(prefix) \(marketingVersion ?? "development build")"
        guard let hash = infoString("ZonogyGitHash"), let build = infoString("CFBundleVersion") else { return base }
        let detail = includesHash ? "\(build) · \(hash)" : build
        return "\(base) (\(detail))"
    }

    /// Reads an Info.plist string, treating missing or blank values as absent.
    private static func infoString(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
