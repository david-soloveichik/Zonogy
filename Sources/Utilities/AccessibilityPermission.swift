import ApplicationServices

/// The Accessibility permission, which lets Zonogy control other apps' windows: whether Zonogy has it, and what
/// System Settings calls it.
enum AccessibilityPermission {
    /// Whether this macOS (27.3 and later) calls the permission System & App Protection Override and lets the user
    /// grant it for only some apps: turning it on asks whether the app may control every app (Override System
    /// Protections) or only apps the user picks (Choose Apps).
    static let isRenamed: Bool = {
        if #available(macOS 27.3, *) { return true }
        return false
    }()

    /// What System Settings calls the permission. (macOS 27.0–27.2 call it Device Control and Data Access, but
    /// Zonogy keeps the old name there.)
    static var name: String {
        isRenamed ? "System & App Protection Override" : "Accessibility"
    }

    /// Whether Zonogy may control every app. From macOS 27.3, AXIsProcessTrusted is also true when the user let
    /// Zonogy control only some apps, which counts here as not granted.
    static var isGranted: Bool {
        if #available(macOS 27.3, *) {
            return AXIsProcessTrustedWithOptions(
                [kAXTrustedCheckOptionTargetBundleIdentifier as String: kAXTrustedCheckTargetAllApplications] as CFDictionary)
        }
        return AXIsProcessTrusted()
    }
}
