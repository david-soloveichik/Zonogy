/// Shared Zonogy version formatting for UI and logs.
import Foundation

enum AppVersion {
    /// Marketing version shown to users, e.g. "1.0" (or a pre-release like "1.0-beta.1"). Only the packaged
    /// app has one: `swift build` runs have no app bundle.
    static var marketingVersion: String {
        infoString("CFBundleShortVersionString") ?? "development build"
    }

    /// Build detail like "805 · ef8f4d6". When scripts/build.sh assembles the app,
    /// it stamps the commit count and short git hash into the bundle's Info.plist.
    /// A plain `swift build` has no stamped hash, so omit the placeholder build number.
    static var buildDetail: String? {
        guard let hash = infoString("ZonogyGitHash") else { return nil }
        let build = infoString("CFBundleVersion")
        return [build, hash].compactMap { $0 }.joined(separator: " · ")
    }

    /// "Zonogy Window Manager 1.0 (805 · ef8f4d6)" for the General tab and logs.
    static var preferencesDisplayString: String {
        displayString(prefix: "Zonogy Window Manager")
    }

    /// "Zonogy 1.0 (805 · ef8f4d6)" for the menu bar's inactive title item.
    static var menuBarDisplayString: String {
        displayString(prefix: "Zonogy")
    }

    /// Joins a product-name prefix with the marketing version and optional build detail.
    private static func displayString(prefix: String) -> String {
        let base = "\(prefix) \(marketingVersion)"
        guard let detail = buildDetail else { return base }
        return "\(base) (\(detail))"
    }

    /// Reads an Info.plist string, treating missing or blank values as absent.
    private static func infoString(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
