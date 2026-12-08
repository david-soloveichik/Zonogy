import Foundation
import AppKit
import ApplicationServices

/// Basic window operations: lookup, show, raise, minimize, and unminimize.
extension WindowController {
    /// Get a managed window by ID
    func window(withId windowId: Int) -> ManagedWindow? {
        return windowRegistry.window(withId: windowId)
    }

    /// Show a window at the specified frame (frame is in screen-local coordinates). Pass
    /// `raise: false` to position without raising (e.g. a zone-navigation swap partner that must
    /// stay behind the moved, focused window). The raise happens only while the window's app is
    /// frontmost, since otherwise it would push a just-unminimized window behind the frontmost
    /// app's windows (see "Focusing a specific window of another application" in
    /// SPECIFICATION-IMPLEMENTATION.md); callers that want the window forward then activate it.
    func showWindow(_ managedWindow: ManagedWindow, at frame: CGRect, on screen: ScreenDescriptor, raise: Bool = true) {
        let effectiveTargetScreenFrame = resolvedTargetScreenFrame(
            for: managedWindow,
            requestedFrame: frame,
            on: screen
        )
        let targetFrame = screen.screenToAccessibility(effectiveTargetScreenFrame)
        cancelAccessibilityFrameRetryIfSuperseded(
            windowId: managedWindow.windowId,
            newTargetFrame: targetFrame,
            reason: "show-window"
        )
        managedWindow.requestedFrame = targetFrame
        let element = managedWindow.backing.element
        // Accessibility API uses screen coordinates directly
        performProgrammaticUpdate(for: managedWindow.windowId) {
            applyScreenFrameWithBestEffort(
                windowId: managedWindow.windowId,
                element: element,
                targetScreenFrame: effectiveTargetScreenFrame,
                screen: screen
            )
        }
        let raised = raise && NSWorkspace.shared.frontmostApplication?.processIdentifier == managedWindow.backing.pid
        if raised {
            _ = AXCall.performAction(element, kAXRaiseAction as CFString)
        }
        let screenIndex = ScreenContextStore.screenIndex(for: screen.displayId) ?? Int(screen.displayId)
        Logger.debug("Showed window \(managedWindow.windowId) on screen \(screenIndex) at frame \(effectiveTargetScreenFrame) (raised: \(raised))")
    }

    /// Raises a window without activating its app. Unless the app is frontmost, this puts the
    /// window just behind the frontmost app's windows: it lifts a window sitting lower (e.g. a
    /// floating occupant moved to another display) but pushes back one already in front of them.
    func raiseWithoutActivating(_ managedWindow: ManagedWindow) {
        _ = AXCall.performAction(managedWindow.backing.element, kAXRaiseAction as CFString)
    }

    /// Minimize a window
    func minimizeWindow(_ managedWindow: ManagedWindow) {
        setMinimized(true, element: managedWindow.backing.element, windowId: managedWindow.windowId)
    }

    /// Unminimize a window. No raise follows: macOS restores it above every window, and a raise
    /// could only push it back (see `showWindow`).
    /// - Parameters:
    ///   - managedWindow: The window to unminimize
    ///   - synchronous: If false (default), adds a small delay to let any pre-positioning settle before the unminimize animation
    func unminimizeWindow(_ managedWindow: ManagedWindow, synchronous: Bool = false) {
        let element = managedWindow.backing.element
        let windowId = managedWindow.windowId
        if synchronous {
            setMinimized(false, element: element, windowId: windowId)
        } else {
            // Small async delay to let pre-positioning settle before unminimize animation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                self.setMinimized(false, element: element, windowId: windowId)
            }
        }
    }

    /// Sets a window's minimized state. The request reaches an application marked as not answering
    /// too (see `AXCall.setAttributeEvenIfUnavailable`), so the window changes once the application
    /// handles it, as Zonogy's records already assume. An application slow to handle the
    /// pre-position writes, for one, can have been marked just before an unminimize.
    private func setMinimized(_ minimized: Bool, element: AXUIElement, windowId: Int) {
        let action = minimized ? "Minimize" : "Unminimize"
        let value: CFBoolean = minimized ? kCFBooleanTrue : kCFBooleanFalse
        guard let status = AXCall.setAttributeEvenIfUnavailable(element, kAXMinimizedAttribute as CFString, value) else {
            Logger.debug("\(action) of window \(windowId) sent again without waiting: its application did not complete the request")
            return
        }
        if status != .success {
            Logger.error("WARNING: \(action) AX call failed for window \(windowId) (error \(status.rawValue))")
        } else {
            Logger.debug("\(minimized ? "Minimized" : "Unminimized") window \(windowId)")
        }
    }
}
