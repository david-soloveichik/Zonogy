import Foundation
import CoreGraphics

/// Detects an application restoring a window's earlier position, size, or both.
/// Each capture or unminimize permits at most one correction, and none once the user
/// moves or resizes the window.
enum FrameRestoreWatch {
    enum Event { case capture, unminimize }

    case inactive
    case minimized(frame: CGRect)
    case watching(original: CGRect, after: Event, since: Date)

    private static let duration: TimeInterval = 2.5

    var isWatching: Bool {
        if case .watching = self { return true }
        return false
    }

    mutating func didUnminimize(at now: Date) {
        if case let .minimized(frame) = self {
            self = .watching(original: frame, after: .unminimize, since: now)
        }
    }

    /// Both moves and resizes report the full frame, in global Accessibility coordinates.
    mutating func consumeRestore(
        to frame: CGRect,
        from previousFrame: CGRect?,
        requested: CGRect,
        tiled: Bool,
        userGesture: Bool,
        now: Date
    ) -> Bool {
        guard case let .watching(original, event, since) = self else { return false }
        guard now.timeIntervalSince(since) < Self.duration else {
            self = .inactive
            return false
        }
        guard tiled || event == .unminimize, !framesRoughlyEqual(frame, requested) else { return false }
        // The user's own move or resize ends the watch: its last notification can arrive
        // after mouse-up, at any frame, and look application-driven.
        guard !userGesture else {
            self = .inactive
            return false
        }

        // A part that didn't revert must still match the request. For example, Phone
        // restores its opening position but keeps the new size.
        let oldPosition = originsRoughlyEqual(frame.origin, original.origin)
        let oldSize = sizesRoughlyEqual(frame.size, original.size)
        guard oldPosition || originsRoughlyEqual(frame.origin, requested.origin),
              oldSize || sizesRoughlyEqual(frame.size, requested.size) else { return false }

        // Require the previous observation to be at the target so the intermediate
        // frame between our two writes cannot count. Illustrator can restore its whole
        // pre-minimize frame before we ever see the requested one.
        let fullReturnAfterUnminimize = event == .unminimize && oldPosition && oldSize
        if !fullReturnAfterUnminimize {
            guard let previousFrame, framesRoughlyEqual(previousFrame, requested) else { return false }
        }
        self = .inactive
        return true
    }
}
