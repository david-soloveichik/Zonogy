import Foundation
import CoreGraphics

/// Recognizes user resizes for both frame restoration and per-app self-resize snapping.
enum WindowResizeHeuristics {
    private static let edgeProximity: CGFloat = 6
    private static let mouseUpGrace: TimeInterval = 0.35

    /// A resize while the left button is held is the user's drag in progress. The cursor is not
    /// compared with the frame then: an app slow to answer can take most of a second to report its
    /// frame (Zoom has taken ~0.9 s mid-drag), so the two describe different moments of the drag.
    /// Just after release the cursor rests where the drag ended, at the window's edge, which tells
    /// a finished drag apart from a click on the app's own controls that made it resize itself.
    static func isLikelyUserEdgeDragResize(mouse: MouseButtons.Snapshot, cocoaFrame: CGRect) -> Bool {
        if mouse.isLeftButtonDown { return true }
        guard mouse.secondsSinceLeftButtonUp <= mouseUpGrace,
              cocoaFrame.width > 0, cocoaFrame.height > 0,
              cocoaFrame.insetBy(dx: -edgeProximity, dy: -edgeProximity).contains(mouse.location) else {
            return false
        }
        return abs(mouse.location.x - cocoaFrame.minX) <= edgeProximity
            || abs(mouse.location.x - cocoaFrame.maxX) <= edgeProximity
            || abs(mouse.location.y - cocoaFrame.minY) <= edgeProximity
            || abs(mouse.location.y - cocoaFrame.maxY) <= edgeProximity
    }
}

/// Pure policy for deciding how a snap-exception window should react to a resize event.
enum WindowSelfResizePolicy {
    enum Action: Equatable {
        /// Treat the resize as a real user edge drag and refresh Sticky Resize tracking.
        case updateManualResizeTracking
        /// Ignore the event because the window is already detached and this does not look user-driven.
        case ignoreWhileDetached
        /// Snap the window back to its zone because the resize looks app-driven.
        case snapToZone
    }

    static func action(
        isAlreadyDetached: Bool,
        isLikelyUserResize: Bool
    ) -> Action {
        if isLikelyUserResize {
            return .updateManualResizeTracking
        }

        if isAlreadyDetached {
            return .ignoreWhileDetached
        }

        return .snapToZone
    }
}

/// Debounces repeated attempts to snap the same window to the same target frame.
struct WindowFrameDebouncer {
    private struct Entry {
        let frame: CGRect
        let timestamp: TimeInterval
    }

    private var entries: [Int: Entry] = [:]
    let minimumInterval: TimeInterval
    let frameTolerance: CGFloat

    init(minimumInterval: TimeInterval, frameTolerance: CGFloat = 2.0) {
        self.minimumInterval = minimumInterval
        self.frameTolerance = frameTolerance
    }

    mutating func shouldAllow(
        windowId: Int,
        targetFrame: CGRect,
        now: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        if let existing = entries[windowId],
           framesRoughlyEqual(existing.frame, targetFrame, tolerance: frameTolerance),
           now - existing.timestamp < minimumInterval {
            return false
        }

        entries[windowId] = Entry(frame: targetFrame, timestamp: now)
        return true
    }

    mutating func clear(windowId: Int) {
        entries.removeValue(forKey: windowId)
    }
}
