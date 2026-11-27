import Foundation
import CoreGraphics

/// Simple assertions for FloatingZoneFillPolicy behavior.
enum FloatingZoneFillPolicyTests {
    @discardableResult
    static func run() -> Bool {
        var allPassed = true

        // Screen-local coordinates of a 1512x982 display with a 33-point menu bar and a
        // 45-point Dock on the left.
        let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visibleArea = CGRect(x: 45, y: 33, width: 1467, height: 949)

        func check(_ frame: CGRect, _ expected: Bool, label: String) {
            let actual = FloatingZoneFillPolicy.fillsVisibleArea(frame, visibleArea: visibleArea)
            guard actual == expected else {
                print("FloatingZoneFillPolicyTests: \(label) failed\n  expected: \(expected)\n  actual:   \(actual)")
                allPassed = false
                return
            }
        }

        // A zoomed window takes exactly the visible area.
        check(visibleArea, true, label: "zoomed-window-fills")

        // A zoomed size that falls a little short on the right and bottom still fills.
        check(CGRect(x: 45, y: 33, width: 1455, height: 932), true, label: "slightly-short-fills")

        // Small margins all around still fill.
        check(visibleArea.insetBy(dx: 8, dy: 8), true, label: "small-margins-fill")

        // A window covering the menu bar (and Dock), as a full-screen presentation does, does not.
        check(display, false, label: "whole-display-does-not-fill")
        check(
            CGRect(x: 45, y: 0, width: 1467, height: 982),
            false,
            label: "window-under-menu-bar-does-not-fill"
        )

        // A typical floating window (at most 80% of the visible area) does not.
        check(visibleArea.insetBy(dx: 147, dy: 95), false, label: "floating-size-does-not-fill")

        // Nearly full but one edge too far from the visible area's edge does not.
        check(CGRect(x: 45, y: 33, width: 1440, height: 949), false, label: "one-edge-short-does-not-fill")

        if allPassed {
            print("FloatingZoneFillPolicyTests: all tests passed")
        }
        return allPassed
    }
}
