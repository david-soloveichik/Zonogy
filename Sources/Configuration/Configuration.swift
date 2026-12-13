import Foundation

/// Top-level configuration for Zonogy, loaded from ~/Library/Application Support/Zonogy/config.json.
/// At startup, config.json is created from bundled defaults if missing, or receives newly introduced
/// defaults (see ExceptionsConfigurationStore).
struct Configuration {
    private struct FileContents: Decodable {
        let ignoredBundleIdentifiers: [String]?
        let bundleExceptions: [ApplicationExceptionRule]?
        let deriveBundleIdFromPathForProcesses: [String]?
    }

    /// Per-app exceptions and ignored apps, Zonogy itself included.
    let applicationExceptionPolicy: ApplicationExceptionPolicy

    static func load(fileManager: FileManager = .default) -> Configuration {
        let config = loadUserConfig(fileManager: fileManager)

        var ignoredBundles = config?.ignoredBundleIdentifiers ?? []

        // Always ignore Zonogy's own bundle identifier
        if let ownBundleId = Bundle.main.bundleIdentifier {
            ignoredBundles.append(ownBundleId)
            Logger.debug("Automatically ignoring own bundle identifier: \(ownBundleId)")
        }

        let exceptionRules = config?.bundleExceptions ?? []
        let deriveBundleProcesses = Set(config?.deriveBundleIdFromPathForProcesses ?? [])
        let exceptionPolicy = ApplicationExceptionPolicy(
            rules: exceptionRules,
            ignoredBundleIdentifiers: ignoredBundles,
            derivedBundleIdentifierProcesses: deriveBundleProcesses
        )

        Logger.debug("Loaded configuration with \(ignoredBundles.count) ignored bundles, \(exceptionRules.count) exception rules, \(deriveBundleProcesses.count) bundle-derived processes")
        return Configuration(applicationExceptionPolicy: exceptionPolicy)
    }

    /// Loads configuration from ~/Library/Application Support/Zonogy/config.json
    private static func loadUserConfig(fileManager: FileManager) -> FileContents? {
        let userConfigURL = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Zonogy/config.json")

        guard fileManager.fileExists(atPath: userConfigURL.path) else {
            Logger.debug("No config.json found at \(userConfigURL.path)")
            return nil
        }
        guard let data = try? Data(contentsOf: userConfigURL),
              let decoded = try? JSONDecoder().decode(FileContents.self, from: data) else {
            Logger.error("Failed to decode config.json at \(userConfigURL.path)")
            return nil
        }
        Logger.debug("Loaded config from \(userConfigURL.path)")
        return decoded
    }
}
