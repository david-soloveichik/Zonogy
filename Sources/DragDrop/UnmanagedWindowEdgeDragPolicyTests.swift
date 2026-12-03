import CoreGraphics
import Foundation

/// Guardrail tests for untracked managed-app window drags over edge pills.
enum UnmanagedWindowEdgeDragPolicyTests {
    static func run() {
        let screen0: CGDirectDisplayID = 1
        let screen1: CGDirectDisplayID = 2
        let addPill = AddZonePillKey(screenId: screen0, side: .right)

        check(
            !UnmanagedWindowEdgeDragPolicy.hasActivated(
                originFrame: CGRect(x: 0, y: 0, width: 100, height: 100),
                latestFrame: CGRect(x: 3, y: 4, width: 100, height: 100),
                threshold: 6
            ),
            "expected movement below threshold to stay inactive"
        )

        check(
            UnmanagedWindowEdgeDragPolicy.hasActivated(
                originFrame: CGRect(x: 0, y: 0, width: 100, height: 100),
                latestFrame: CGRect(x: 6, y: 0, width: 100, height: 100),
                threshold: 6
            ),
            "expected movement at threshold to activate"
        )

        check(
            UnmanagedWindowEdgeDragPolicy.edgeDropTarget(
                hoveredAddZonePill: addPill,
                hoveredFloatingScreenId: screen1
            ) == .addZone(addPill),
            "expected add-zone edge target to win over floating edge target"
        )

        check(
            UnmanagedWindowEdgeDragPolicy.edgeDropTarget(
                hoveredAddZonePill: nil,
                hoveredFloatingScreenId: screen1
            ) == .floatingZone(screen1),
            "expected floating-zone edge target when no add-zone target is hovered"
        )

        check(
            UnmanagedWindowEdgeDragPolicy.edgeDropTarget(
                hoveredAddZonePill: nil,
                hoveredFloatingScreenId: nil
            ) == nil,
            "expected no edge target when no edge pill is hovered"
        )
    }
}
