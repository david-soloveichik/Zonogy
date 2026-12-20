/// Takes over the left-button gestures that are Zonogy's although they begin on other applications'
/// windows: while CmdTab shows, a click retargets a zone; while the gesture modifiers (Control-Command
/// by default) are held, a click targets a zone, a double-click on a managed window collapses its
/// display to one tiling zone (as Control-Cmd-0 does), and a drag moves the managed window pressed, as
/// if by its title bar (a grab, see `WindowGrabDrag`). The delegate decides at the press whether it is
/// Zonogy's, and the whole gesture is then swallowed (see `PressGestureInterceptor`).
///
/// The press tap is serviced by its own thread. Nearly every press concerns only the app under the
/// cursor: while the WinShot chooser shows every press passes, and otherwise, with CmdTab hidden and
/// the gesture modifiers not held, the press passes at once, so ordinary clicks never wait on
/// Zonogy's main thread. Only the remaining presses are handed to the delegate on the main thread,
/// synchronously, because whether to take one over depends on zone geometry and window frames that
/// live there.

import ApplicationServices
import Foundation

/// A press taken over, as the delegate described it when it happened.
struct MouseGesturePress {
    /// Where the press happened, in accessibility coordinates.
    let location: CGPoint
    /// The managed window a drag from the press grabs, if any.
    var grabbedWindowId: Int?
    /// What clicking does, run at the release; nil when the press did all there is to do.
    var click: (() -> Void)?
}

protocol MouseGestureInterceptorDelegate: AnyObject {
    /// Called on the main thread while the system waits for the press's fate: the press to take
    /// over, or nil to let it through.
    /// - Parameter clickCount: WindowServer-tracked click state on this mouse-down (1 for single,
    ///   2 for second click within the system double-click window at the same location, etc).
    func mouseGestureInterceptor(
        _ interceptor: MouseGestureInterceptor,
        claimPressAt location: CGPoint,
        modifiers: CGEventFlags,
        clickCount: Int
    ) -> MouseGesturePress?

    /// The press on the managed window `windowId` became a drag. True starts a grab, which the
    /// calls below follow.
    func mouseGestureInterceptor(
        _ interceptor: MouseGestureInterceptor,
        beginGrabOf windowId: Int,
        pressedAt location: CGPoint
    ) -> Bool

    func mouseGestureInterceptor(_ interceptor: MouseGestureInterceptor, grabDidMoveTo point: CGPoint)

    func mouseGestureInterceptor(_ interceptor: MouseGestureInterceptor, grabDidEndAt point: CGPoint)

    /// The grab ended without its release (see `PressGestureClaimant.abortDrag`).
    func mouseGestureInterceptorGrabDidAbort(_ interceptor: MouseGestureInterceptor)

    /// A gesture taken over ended (see `PressGestureClaimant.didSwallowRelease`).
    func mouseGestureInterceptorDidSwallowRelease(_ interceptor: MouseGestureInterceptor)
}

final class MouseGestureInterceptor {
    weak var delegate: MouseGestureInterceptorDelegate?

    /// Chooser state mirrored for the tap thread. While the WinShot chooser shows, every press
    /// passes; while CmdTab shows, every press is the delegate's. The delegate re-checks both, so a
    /// mirror that lags by a moment costs nothing but a main-thread hop or a passed press.
    @ThreadSafe var isCmdTabActive = false
    @ThreadSafe var isWinShotChooserActive = false

    private lazy var gesture = PressGestureInterceptor(name: "MouseGestureInterceptor", claimant: self)

    func start(delegate: MouseGestureInterceptorDelegate) {
        self.delegate = delegate
        gesture.isPressTapEnabled = true
        gesture.start()
    }

    func stop() {
        gesture.stop()
    }

    /// Ends the gesture taken over, if any, without its release (see
    /// `PressGestureInterceptor.abandonGesture`).
    func abandonGesture() {
        gesture.abandonGesture()
    }
}

// MARK: - PressGestureClaimant

extension MouseGestureInterceptor: PressGestureClaimant {
    /// Runs on the mouse tap thread. With CmdTab hidden, only a gesture-modifier press can be
    /// Zonogy's; everything else passes here, without involving the main thread.
    func mayClaimPress(_ event: CGEvent) -> Bool {
        !isWinShotChooserActive
            && (isCmdTabActive || event.flags.contains(ModifierCombinationPreferences.mouseGestures.modifiers.cgEventFlags))
    }

    func claimPress(_ event: CGEvent) -> MouseGesturePress? {
        delegate?.mouseGestureInterceptor(
            self,
            claimPressAt: event.location,
            modifiers: event.flags,
            clickCount: Int(event.getIntegerValueField(.mouseEventClickState))
        )
    }

    /// Only a press on a managed window drags; a drag from anywhere else is swallowed and does
    /// nothing.
    func beginDrag(of press: MouseGesturePress, at point: CGPoint) -> Bool {
        guard let windowId = press.grabbedWindowId else {
            return false
        }
        return delegate?.mouseGestureInterceptor(self, beginGrabOf: windowId, pressedAt: press.location) ?? false
    }

    func updateDrag(to point: CGPoint) {
        delegate?.mouseGestureInterceptor(self, grabDidMoveTo: point)
    }

    func endDrag(at point: CGPoint) {
        delegate?.mouseGestureInterceptor(self, grabDidEndAt: point)
    }

    func abortDrag() {
        delegate?.mouseGestureInterceptorGrabDidAbort(self)
    }

    func click(_ press: MouseGesturePress, release: CGEvent) {
        press.click?()
    }

    func didSwallowRelease() {
        delegate?.mouseGestureInterceptorDidSwallowRelease(self)
    }
}
