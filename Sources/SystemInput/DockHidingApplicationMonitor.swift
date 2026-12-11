import AppKit

/// Remembers the application that last hid the Dock through its presentation options while it was
/// frontmost, as some full-screen games do whenever they have keyboard focus. While the Dock is
/// hidden that way, applications ignore an Accessibility unminimize. Such a game shows the Dock
/// again whenever it loses keyboard focus, to the Launcher for one, so checking the current options
/// at a selection can miss it; the remembered application doesn't. See "Unminimizing while an
/// application hides the Dock" in SPECIFICATION-IMPLEMENTATION.md.
final class DockHidingApplicationMonitor {
    private var observation: NSKeyValueObservation?
    private var pid: pid_t?

    func start() {
        observation = NSApp.observe(\.currentSystemPresentationOptions, options: [.initial]) { [weak self] application, _ in
            guard let self,
                  application.currentSystemPresentationOptions.contains(.hideDock),
                  let frontmost = NSWorkspace.shared.frontmostApplication,
                  frontmost.processIdentifier != self.pid else {
                return
            }
            self.pid = frontmost.processIdentifier
            Logger.debug("Dock hidden by \(frontmost.localizedName ?? "unknown") (pid \(frontmost.processIdentifier))")
        }
    }

    /// Whether the frontmost application is the one last seen hiding the Dock (it may have
    /// stopped since, for example on leaving full screen).
    var frontmostApplicationHidesDock: Bool {
        guard let pid else {
            return false
        }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }
}
