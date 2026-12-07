import Foundation
import CoreGraphics

/// Lightweight runtime assertions for FrameRetryPolicy's settle decisions.
enum FrameRetryPolicyTests {
    static func run() {
        // Settled only when positioned and the write was conclusive. A min/max-constrained
        // window takes the write (conclusive) but stays a different size — still settled.
        check(
            FrameRetryPolicy.hasSettled(originAtTarget: true, writeConclusive: true),
            "settled when origin is at target and the write was conclusive"
        )

        // Rejected write at a correct origin (the NordVPN-at-creation case): not settled.
        check(
            !FrameRetryPolicy.hasSettled(originAtTarget: true, writeConclusive: false),
            "not settled when the write was inconclusive, even at a correct origin"
        )

        // Origin not yet at target though the write was conclusive (drift / mid-move): not settled.
        check(
            !FrameRetryPolicy.hasSettled(originAtTarget: false, writeConclusive: true),
            "not settled while the origin has not reached the target"
        )

        // Neither done: not settled.
        check(
            !FrameRetryPolicy.hasSettled(originAtTarget: false, writeConclusive: false),
            "not settled when neither origin nor write is done"
        )

        acceptedWriteCases()
    }

    /// Frames from the 2026-12-06 Mail incident, in the target display's local coordinates: the
    /// window started on the display below-left of the target display and came out 628 wide.
    private static func acceptedWriteCases() {
        let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let target = CGRect(x: 8, y: 38, width: 948, height: 1034)
        let capped = CGRect(x: 8, y: 38, width: 628, height: 1034)
        let otherDisplayStart = CGRect(x: -370, y: 1208, width: 546, height: 759)
        let sameDisplayStart = CGRect(x: 500, y: 300, width: 546, height: 759)

        func conclusive(_ start: CGRect?, _ final: CGRect?, _ target: CGRect = target) -> Bool {
            FrameRetryPolicy.acceptedWriteIsConclusive(startFrame: start, finalFrame: final, target: target, displayBounds: display)
        }

        check(!conclusive(otherDisplayStart, capped), "short of the target after a move from another display: inconclusive")
        check(conclusive(otherDisplayStart, target), "at the target after a move from another display: conclusive")
        check(conclusive(sameDisplayStart, capped), "short of the target after a move within the display: conclusive (a size limit)")
        check(!conclusive(nil, capped), "short of the target from an unreadable start: inconclusive")
        check(!conclusive(otherDisplayStart, nil), "an unreadable result after a move from another display: inconclusive")
        check(conclusive(sameDisplayStart, nil), "an unreadable result after a move within the display: conclusive")

        // A window resized in place is not moved between displays, even if most of it hangs off
        // the display (a minimum width wider than a zone at the display's right edge).
        let narrowZone = CGRect(x: 1500, y: 38, width: 412, height: 1034)
        let hangingOff = CGRect(x: 1500, y: 38, width: 900, height: 1034)
        check(conclusive(hangingOff, hangingOff, narrowZone), "a resize in place that stays wide: conclusive")

        // A window straddling two displays started on the one holding its center.
        let mostlyOnTarget = CGRect(x: -100, y: 500, width: 600, height: 400)
        let mostlyElsewhere = CGRect(x: -500, y: 500, width: 600, height: 400)
        check(conclusive(mostlyOnTarget, capped), "a straddling window centered on the target display started there")
        check(!conclusive(mostlyElsewhere, capped), "a straddling window centered on another display started there")
    }
}
