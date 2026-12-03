import Foundation
import CoreGraphics

/// Lightweight runtime assertions for width-preserving per-app frame exceptions.
enum WidthPreservingFramePolicyTests {
    static func run() {
        let requested = CGRect(x: 100, y: 50, width: 500, height: 700)
        let current = CGRect(x: 20, y: 10, width: 860, height: 640)

        let preserved = WidthPreservingFramePolicy.resolvedFrame(
            requestedFrame: requested,
            currentFrame: current,
            preserveWidth: true
        )
        check(preserved.origin == requested.origin, "width-preserving mode should keep the requested origin")
        check(preserved.size.width == current.width, "width-preserving mode should reuse the current width")
        check(preserved.size.height == requested.height, "width-preserving mode should still use the requested height")

        let disabled = WidthPreservingFramePolicy.resolvedFrame(
            requestedFrame: requested,
            currentFrame: current,
            preserveWidth: false
        )
        check(disabled == requested, "disabled width preservation should return the requested frame unchanged")

        let missingCurrent = WidthPreservingFramePolicy.resolvedFrame(
            requestedFrame: requested,
            currentFrame: nil,
            preserveWidth: true
        )
        check(missingCurrent == requested, "missing current frame should fall back to the requested frame")

        let invalidCurrent = WidthPreservingFramePolicy.resolvedFrame(
            requestedFrame: requested,
            currentFrame: CGRect(x: 0, y: 0, width: 0, height: 400),
            preserveWidth: true
        )
        check(invalidCurrent == requested, "invalid current widths should fall back to the requested frame")
    }
}
