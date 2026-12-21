import AppKit
import Foundation

/// Whether the gesture modifiers switch a drag's mode, and per-app mouse-gesture exceptions
/// (gesture-modifier presses and external-drag interception).
extension AppController {
    /// Whether the drag in progress is switched from its starting mode. Each tap of the gesture
    /// modifiers (Control-Command by default) switches a window drag's mode (see `DragModeSwitch`);
    /// any other drag, such as one from another app, is switched while they are all held.
    internal var isDragModeSwitched: Bool {
        windowController.dragModeSwitch?.isSwitched
            ?? NSEvent.modifierFlags.contains(ModifierCombinationPreferences.mouseGestures.modifiers.nsEventFlags)
    }

    /// Whether a gesture-modifier press on the window numbered `windowNumber`, the topmost window
    /// under it, goes to the window's application instead (its `disableMouseGestures` exception).
    internal func shouldPassThroughGestureModifierPress(onWindowNumber windowNumber: Int) -> Bool {
        mouseGesturesDisabled(
            forBundleIdentifier: WindowServerWindowList.ownerPid(of: windowNumber)
                .flatMap(windowController.applicationExceptionPolicy.bundleIdentifier(ofPid:))
        )
    }

    internal func shouldApplyGestureModifierExternalDrag() -> Bool {
        isDragModeSwitched && !mouseGesturesDisabled(
            forBundleIdentifier: externalDragSourceBundleIdentifier
        )
    }

    internal func noteExternalDragSourceBundleIdentifierIfNeeded() {
        guard externalDragSourceBundleIdentifier == nil,
              let frontmostApp = NSWorkspace.shared.frontmostApplication,
              frontmostApp.processIdentifier != getpid() else {
            return
        }

        externalDragSourceBundleIdentifier = windowController.applicationExceptionPolicy.bundleIdentifier(of: frontmostApp)
        if let bundleIdentifier = externalDragSourceBundleIdentifier {
            Logger.debug("Captured external drag source bundle \(bundleIdentifier)")
        }
    }

    internal func resetExternalDragSourceBundleIdentifier(reason: String) {
        guard let bundleIdentifier = externalDragSourceBundleIdentifier else {
            return
        }

        Logger.debug("Reset external drag source bundle \(bundleIdentifier) (reason: \(reason))")
        externalDragSourceBundleIdentifier = nil
    }

    private func mouseGesturesDisabled(forBundleIdentifier bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else {
            return false
        }

        return windowController.applicationExceptionPolicy
            .disablesMouseGestures(forBundleIdentifier: bundleIdentifier)
    }
}
