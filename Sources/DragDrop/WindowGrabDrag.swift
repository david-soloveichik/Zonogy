/// One grab: a managed window dragged from anywhere in it with the gesture modifiers held (see
/// `MouseGestureInterceptor`). Moves the window to keep the point grabbed under the pointer, as a
/// title-bar drag would, and leaves the rest to the drag pipeline, which follows the window's
/// reported moves as it follows a title-bar drag's.
///
/// Positions are written off the main thread, and while a write is in flight only the newest
/// position waits, so a slow application lags the pointer instead of falling ever further behind.
///
/// While the grab lasts, Zonogy sees what it would see in a title-bar drag: the left button counts
/// as held although its press never reached the session (see `MouseButtons`). The gesture modifiers
/// held to grab the window only grab it: the grab starts as a plain drag, and once they are
/// released, each tap switches its mode as in any drag (see `DragModeSwitch`).

import AppKit
import ApplicationServices

final class WindowGrabDrag {
    let windowId: Int

    private static let writeQueue = DispatchQueue(label: "com.dsemeas.zonogy.window-grab", qos: .userInteractive)

    private let element: AXUIElement
    /// From the window's origin to the point grabbed.
    private var grabOffset: CGVector
    /// The window's size, as at the grab or as the grab last resized it.
    private var windowSize: CGSize
    private var movesWindow = true
    private var isWriting = false
    private var pendingOrigin: CGPoint?

    /// Grabs the window at `point`, while its frame is `frame` (both in accessibility coordinates).
    init(windowId: Int, element: AXUIElement, frame: CGRect, grabbedAt point: CGPoint) {
        self.windowId = windowId
        self.element = element
        grabOffset = CGVector(dx: point.x - frame.minX, dy: point.y - frame.minY)
        windowSize = frame.size
        MouseButtons.isLeftButtonHeldByGrab = true
    }

    /// Moves the window to keep the point grabbed under `point`.
    func follow(_ point: CGPoint) {
        guard movesWindow else {
            return
        }
        let origin = origin(under: point)
        if isWriting {
            pendingOrigin = origin
        } else {
            write(origin)
        }
    }

    /// Resizes the window to `size`: the point grabbed keeps its place in the window, which moves to
    /// keep it under `point`. The size is written in turn with the grab's moves, before the next.
    func resize(to size: CGSize, under point: CGPoint) {
        let element = element
        Self.writeQueue.async {
            WindowController.resizeDraggedWindow(element, to: size)
        }
        grabOffset = CGVector(
            dx: grabOffset.dx * size.width / windowSize.width,
            dy: grabOffset.dy * size.height / windowSize.height
        )
        windowSize = size
        follow(point)
    }

    /// Stops moving the window, leaving it where it is.
    func stopMoving() {
        movesWindow = false
        pendingOrigin = nil
    }

    /// The grab lets go of the button. Released at `point`, the window comes to rest under it before
    /// this returns, after the write in flight, so the drop reads where the window ends up; with
    /// its release unseen (nil), the window stays where it is.
    func release(at point: CGPoint?) {
        if movesWindow, let point {
            let element = element
            let origin = origin(under: point)
            Self.writeQueue.sync {
                Self.move(element, to: origin)
            }
        }
        stopMoving()
        MouseButtons.isLeftButtonHeldByGrab = false
    }

    private func origin(under point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - grabOffset.dx, y: point.y - grabOffset.dy)
    }

    private func write(_ origin: CGPoint) {
        isWriting = true
        let element = element
        Self.writeQueue.async { [weak self] in
            Self.move(element, to: origin)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isWriting = false
                if let next = self.pendingOrigin {
                    self.pendingOrigin = nil
                    self.write(next)
                }
            }
        }
    }

    private static func move(_ element: AXUIElement, to origin: CGPoint) {
        var origin = origin
        guard let value = AXValueCreate(.cgPoint, &origin) else {
            return
        }
        AXEnhancedUserInterface.whileOff(for: element) {
            AXCall.setAttribute(element, kAXPositionAttribute as CFString, value)
        }
    }
}
