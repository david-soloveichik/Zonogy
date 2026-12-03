import CoreGraphics
import Foundation

/// Lightweight runtime assertions for ActiveFit reveal-state reuse decisions.
enum ActiveFitRevealStatePolicyTests {
    static func run() {
        let tolerance: CGFloat = 1.0
        let revealFrame = CGRect(x: 823, y: 33, width: 1097, height: 895)
        let restFrame = CGRect(x: 1297, y: 33, width: 1097, height: 895)

        check(
            !ActiveFitRevealStatePolicy.shouldReuseExistingRevealFrame(
                existingRevealFrame: nil,
                desiredRevealFrame: revealFrame,
                actualFrame: revealFrame,
                tolerance: tolerance
            ),
            "missing cached reveal frame should force a reveal move"
        )

        check(
            ActiveFitRevealStatePolicy.shouldReuseExistingRevealFrame(
                existingRevealFrame: revealFrame,
                desiredRevealFrame: revealFrame,
                actualFrame: revealFrame,
                tolerance: tolerance
            ),
            "matching cached and actual reveal frames should reuse reveal state"
        )

        check(
            !ActiveFitRevealStatePolicy.shouldReuseExistingRevealFrame(
                existingRevealFrame: revealFrame,
                desiredRevealFrame: revealFrame,
                actualFrame: restFrame,
                tolerance: tolerance
            ),
            "rest-position actual frame should force reapplying reveal geometry"
        )

        check(
            !ActiveFitRevealStatePolicy.shouldReuseExistingRevealFrame(
                existingRevealFrame: revealFrame,
                desiredRevealFrame: CGRect(x: 700, y: 33, width: 1097, height: 895),
                actualFrame: revealFrame,
                tolerance: tolerance
            ),
            "changed desired reveal frame should not reuse stale cached state"
        )

        let cachedKey = ZoneKey(screenId: 11, index: 2)
        let reassignedKey = ActiveFitRevealStatePolicy.restTransitionZoneKey(
            cachedZoneKey: cachedKey,
            currentScreenId: 11,
            currentZoneIndex: 1
        )
        check(
            reassignedKey == ZoneKey(screenId: 11, index: 1),
            "rest transition should use the current assignment after zone reindexing"
        )

        let fallbackKey = ActiveFitRevealStatePolicy.restTransitionZoneKey(
            cachedZoneKey: cachedKey,
            currentScreenId: nil,
            currentZoneIndex: nil
        )
        check(
            fallbackKey == cachedKey,
            "rest transition should fall back to cached reveal state when current assignment is unavailable"
        )
    }
}
