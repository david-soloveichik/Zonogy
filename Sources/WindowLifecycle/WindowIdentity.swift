import Foundation
import AppKit
import ApplicationServices

/// A window as a WinShot snapshot records it: its managed window id, which restores it, and its
/// application and title, which the chooser and the log show.
struct WindowIdentity {
    let windowId: Int
    let bundleIdentifier: String?
    let windowTitle: String?

    static func make(from managed: ManagedWindow) -> WindowIdentity {
        let pid = managed.backing.pid
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier

        let title: String?
        let element = managed.backing.element
        var value: CFTypeRef?
        if AXCall.copyAttribute(element, kAXTitleAttribute as CFString, &value) == .success,
           let candidate = value as? String,
           !candidate.isEmpty {
            title = candidate
        } else {
            title = nil
        }

        return WindowIdentity(
            windowId: managed.windowId,
            bundleIdentifier: bundle,
            windowTitle: title
        )
    }
}
