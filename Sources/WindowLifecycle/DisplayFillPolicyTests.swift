import Foundation
import CoreGraphics

/// Simple assertions for DisplayFillPolicy behavior.
enum DisplayFillPolicyTests {
    static func run() {
        // Screen-local coordinates of a 1512x982 display with a 33-point menu bar and a
        // 45-point Dock on the left.
        let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visibleArea = CGRect(x: 45, y: 33, width: 1467, height: 949)

        func checkFill(_ frame: CGRect, _ expected: Bool, label: String, line: UInt = #line) {
            let actual = DisplayFillPolicy.fillsVisibleArea(frame, visibleArea: visibleArea)
            guard actual == expected else {
                fail("\(label) failed\n  expected: \(expected)\n  actual:   \(actual)", line: line)
                return
            }
        }

        // A zoomed window takes exactly the visible area.
        checkFill(visibleArea, true, label: "zoomed-window-fills")

        // A zoomed size that falls a little short on the right and bottom still fills.
        checkFill(CGRect(x: 45, y: 33, width: 1455, height: 932), true, label: "slightly-short-fills")

        // Small margins all around still fill.
        checkFill(visibleArea.insetBy(dx: 8, dy: 8), true, label: "small-margins-fill")

        // A window covering the menu bar (and Dock), as a full-screen presentation does, does not.
        checkFill(display, false, label: "whole-display-does-not-fill")
        checkFill(
            CGRect(x: 45, y: 0, width: 1467, height: 982),
            false,
            label: "window-under-menu-bar-does-not-fill"
        )

        // A typical floating window (at most 80% of the visible area) does not.
        checkFill(visibleArea.insetBy(dx: 147, dy: 95), false, label: "floating-size-does-not-fill")

        // Nearly full but one edge too far from the visible area's edge does not.
        checkFill(CGRect(x: 45, y: 33, width: 1440, height: 949), false, label: "one-edge-short-does-not-fill")
    }
}
