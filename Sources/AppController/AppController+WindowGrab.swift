/// Drags a managed window grabbed anywhere in it with the gesture modifiers held, as if by its title
/// bar: Zonogy moves the window (see `WindowGrabDrag`), and the drag pipeline follows its moves as it
/// follows a title-bar drag's.
import AppKit

extension AppController {
    // MARK: - MouseGestureInterceptorDelegate: grabs

    func mouseGestureInterceptor(
        _ interceptor: MouseGestureInterceptor,
        beginGrabOf windowId: Int,
        pressedAt location: CGPoint
    ) -> Bool {
        endWindowGrab()
        guard let managed = windowController.window(withId: windowId),
              let frame = windowController.actualFrameInAccessibilityCoordinates(for: managed),
              frame.width > 0, frame.height > 0 else {
            return false
        }
        // Before the drag begins, which reads the gesture modifiers at once.
        windowGrab = WindowGrabDrag(windowId: windowId, element: managed.backing.element, frame: frame, grabbedAt: location)
        windowController.beginGrabDrag(for: managed, frame: frame)
        // Fronted as pressing its title bar would.
        raiseWindow(managed)
        return true
    }

    func mouseGestureInterceptor(_ interceptor: MouseGestureInterceptor, grabDidMoveTo point: CGPoint) {
        stopWindowGrabIfDragEnded()
        windowGrab?.follow(point)
        // As a title-bar drag's monitor does on each move of the pointer: the drag follows the
        // pointer while the window's moves are still unreported.
        windowController.handleMouseDragged()
    }

    func mouseGestureInterceptor(_ interceptor: MouseGestureInterceptor, grabDidEndAt point: CGPoint) {
        stopWindowGrabIfDragEnded()
        windowGrab?.release(at: point)
    }

    /// The window stays where the grab left it, and the drag ends at the release, as a title-bar
    /// drag would.
    func mouseGestureInterceptorGrabDidAbort(_ interceptor: MouseGestureInterceptor) {
        windowGrab?.release(at: nil)
    }

    func mouseGestureInterceptorDidSwallowRelease(_ interceptor: MouseGestureInterceptor) {
        // No event monitor sees the swallowed release, so whatever waits for it (a drag, actions
        // due at the release) is told here. The grab ends after the drop, which reads the gesture
        // modifiers too.
        windowController.handleMouseUp()
        endWindowGrab()
    }

    /// Once Zonogy ends the grabbed window's drag itself (the window was minimized or closed, say),
    /// the grab leaves the window where it is.
    private func stopWindowGrabIfDragEnded() {
        guard let windowGrab, windowController.currentDraggingWindowId != windowGrab.windowId else {
            return
        }
        windowGrab.stopMoving()
    }

    internal func endWindowGrab() {
        windowGrab?.end()
        windowGrab = nil
    }
}
