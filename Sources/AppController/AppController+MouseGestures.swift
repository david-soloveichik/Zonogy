import AppKit
import Foundation

/// Whether the gesture modifiers are held, and per-app mouse-gesture exceptions (gesture-modifier
/// presses and external-drag interception).
extension AppController {
    /// True while the configured gesture modifiers (Control-Command by default) are all held,
    /// except while they are still the hold that grabbed the window being dragged (see
    /// `WindowGrabDrag`). Once the Toggle Destination w/ Focused Window shortcut has been pressed
    /// during a drag, the shortcut decides instead until the drop: they count as held while it has
    /// the drag promoted (see `WindowController.toggleDragPromotion`).
    internal var areGestureModifiersHeld: Bool {
        windowController.shortcutPromotesDrag
            ?? (NSEvent.modifierFlags.contains(ModifierCombinationPreferences.mouseGestures.modifiers.nsEventFlags)
                && windowGrab?.holdsGrabModifiers != true)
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
        areGestureModifiersHeld && !mouseGesturesDisabled(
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
