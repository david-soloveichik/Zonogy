import Foundation
import CoreGraphics

/// Pure decisions for the accessibility frame-retry chain: has a window's move/resize settled?
/// Settled = the origin is at the target AND the AX write was conclusive.
///
/// The subtle half is "conclusive". A window that *accepts* the write but lands at a different
/// size (a min/max-size constraint) has given its final answer: its frame is permanent, so
/// retrying would only loop and fight ActiveFit. An inconclusive write is transient — not
/// settled, so the chain keeps retrying even at a correct origin. That is a *rejected* write
/// (e.g. a window queried just after creation, before it can be resized), or an accepted one
/// that moved a window from another display and left it short of the target: until the move
/// reaches the WindowServer, macOS can judge the new size against the display the window left,
/// keeping the window's right edge on it. So we key on whether the write was conclusive, not on
/// whether the resulting frame matches.
enum FrameRetryPolicy {
    /// - Parameters:
    ///   - originAtTarget: whether the window's current origin matches the target origin.
    ///   - writeConclusive: whether the most recent AX write (position and size) was conclusive.
    ///     `false` means the app rejected it, or it moved a window from another display and left
    ///     it short of the target.
    /// - Returns: `true` if the frame has settled (the chain should stop retrying).
    static func hasSettled(originAtTarget: Bool, writeConclusive: Bool) -> Bool {
        originAtTarget && writeConclusive
    }

    /// Whether a write the app accepted was conclusive: it was unless it moved the window from
    /// another display and left it short of the target. An unreadable frame counts against it:
    /// an unknown start may have been another display, an unknown result may be short.
    /// - Parameters:
    ///   - startFrame: the window's frame before the write (nil when unreadable). The display
    ///     holding its center is where it started.
    ///   - finalFrame: the window's frame after the write (nil when unreadable).
    ///   - target: the frame written.
    ///   - displayBounds: the target display's bounds.
    ///   All frames are in the target display's local coordinates.
    static func acceptedWriteIsConclusive(startFrame: CGRect?, finalFrame: CGRect?, target: CGRect, displayBounds: CGRect) -> Bool {
        if let finalFrame, roughlyEqual(finalFrame, target) {
            return true
        }
        guard let startFrame else {
            return false
        }
        // A window that started at the target origin was resized in place, not moved.
        return roughlyEqual(startFrame.origin, target.origin)
            || displayBounds.contains(CGPoint(x: startFrame.midX, y: startFrame.midY))
    }

    /// The tolerance of WindowController's frame comparisons.
    private static let tolerance: CGFloat = 2

    private static func roughlyEqual(_ lhs: CGPoint, _ rhs: CGPoint) -> Bool {
        abs(lhs.x - rhs.x) <= tolerance && abs(lhs.y - rhs.y) <= tolerance
    }

    private static func roughlyEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        roughlyEqual(lhs.origin, rhs.origin)
            && abs(lhs.width - rhs.width) <= tolerance
            && abs(lhs.height - rhs.height) <= tolerance
    }
}
