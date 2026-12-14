import Foundation

/// Top-level configuration for Zonogy, loaded from ~/Library/Application Support/Zonogy/config.json.
/// Before Zonogy loads it, at startup or to reload it, config.json is created from bundled defaults if
/// missing, or receives newly introduced defaults (see ExceptionsConfigurationStore).
struct Configuration {
    private struct FileContents: Decodable {
        let ignoredBundleIdentifiers: [String]?
        let bundleExceptions: [ApplicationExceptionRule]?
        let deriveBundleIdFromPathForProcesses: [String]?
    }

    /// Per-app exceptions and ignored apps, Zonogy itself included.
    let applicationExceptionPolicy: ApplicationExceptionPolicy
    /// The same exceptions and ignored apps as Preferences → Exceptions lists them, without Zonogy.
    let exceptionsEntries: [ExceptionsPreferencesEntry]

    /// The configuration without config.json: no exceptions, and only Zonogy itself ignored.
    static var withoutUserConfig: Configuration {
        Configuration(contents: nil)
    }

    /// Loads ~/Library/Application Support/Zonogy/config.json, or returns nil when it exists but
    /// can't be read or decoded. Without the file, the configuration is `withoutUserConfig`.
    static func load(fileManager: FileManager = .default) -> Configuration? {
        let userConfigURL = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Zonogy/config.json")

        guard fileManager.fileExists(atPath: userConfigURL.path) else {
            Logger.debug("No config.json found at \(userConfigURL.path)")
            return withoutUserConfig
        }
        guard let data = try? Data(contentsOf: userConfigURL),
              let contents = try? JSONDecoder().decode(FileContents.self, from: data) else {
            Logger.error("Failed to decode config.json at \(userConfigURL.path)")
            return nil
        }
        Logger.debug("Loaded config from \(userConfigURL.path)")
        return Configuration(contents: contents)
    }

    private init(contents: FileContents?) {
        var ignoredBundles = contents?.ignoredBundleIdentifiers ?? []

        // Always ignore Zonogy's own bundle identifier
        if let ownBundleId = Bundle.main.bundleIdentifier {
            ignoredBundles.append(ownBundleId)
            Logger.debug("Automatically ignoring own bundle identifier: \(ownBundleId)")
        }

        let exceptionRules = contents?.bundleExceptions ?? []
        let deriveBundleProcesses = Set(contents?.deriveBundleIdFromPathForProcesses ?? [])
        applicationExceptionPolicy = ApplicationExceptionPolicy(
            rules: exceptionRules,
            ignoredBundleIdentifiers: ignoredBundles,
            derivedBundleIdentifierProcesses: deriveBundleProcesses
        )
        exceptionsEntries = ExceptionsPreferencesEntry.buildEntries(
            rules: exceptionRules,
            ignoredBundleIdentifiers: contents?.ignoredBundleIdentifiers ?? []
        )

        Logger.debug("Loaded configuration with \(ignoredBundles.count) ignored bundles, \(exceptionRules.count) exception rules, \(deriveBundleProcesses.count) bundle-derived processes")
    }
}
