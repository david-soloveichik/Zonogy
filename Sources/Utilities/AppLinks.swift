/// Shared links for Zonogy support and feature setup, opened through the system.
import Foundation
import AppKit

enum AppLinks {
    /// Owner and repository name. Zonogy's GitHub links are built from it, so moving the
    /// repository is a one-line change.
    private static let repositorySlug = "david-soloveichik/Zonogy"

    /// Repository home, opened from the menu bar's Help submenu.
    static let repository = URL(string: "https://github.com/\(repositorySlug)")!
    /// The README's Additional Suggestions, linked from the Finish setting up page (a sheet in Preferences > General).
    static let additionalSuggestions = URL(string: "https://github.com/\(repositorySlug)#additional-suggestions")!
    /// Setup steps on the Experimental Features page, linked from Preferences > Experimental.
    static let experimentalFeaturesSetup = URL(string: "https://github.com/\(repositorySlug)/blob/main/docs/experimental-features.md#setup")!
    /// New issue form, for feedback the user is happy to file in public.
    static let feedbackIssue = URL(string: "https://github.com/\(repositorySlug)/issues/new")!
    /// New message to the maintainer, for feedback the user would rather keep private.
    static let feedbackEmail = URL(string: "mailto:david.soloveichik@utexas.edu?subject=Zonogy%20Feedback")!

    /// System Settings' Desktop & Dock pane, where the tour's recommended settings are.
    static let desktopAndDockSettings = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!

    /// Hands a link to whichever app the user has chosen for it (browser, email client, ...).
    /// Nothing can be done about a refusal beyond noting it.
    static func open(_ url: URL) {
        if !NSWorkspace.shared.open(url) {
            Logger.error("Failed to open \(url.absoluteString)")
        }
    }
}
