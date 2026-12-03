import Foundation

/// Guardrail tests for `DisplacedWindowPlanner` to ensure shared displacement behavior stays consistent.
enum DisplacedWindowPlannerTests {
    private struct StubWindow: WindowIdProviding {
        let windowId: Int
    }

    static func run() {
        do {
            var events: [String] = []
            let plan = DisplacedWindowPlanner.planIfNeeded(
                existingWindowId: nil,
                incomingWindowId: 1,
                lookupWindow: { (_: Int) -> StubWindow? in nil },
                evictExistingWindowId: { _ in events.append("evict") },
                clearDisplacedAssignment: { (_: StubWindow) in events.append("clear") },
                finalizeDisplaced: { (_: StubWindow) in events.append("finalize") }
            )
            check(plan == nil, "no occupant should produce no plan")
            check(events.isEmpty, "no occupant should not call any hooks")
        }

        do {
            var events: [String] = []
            let plan = DisplacedWindowPlanner.planIfNeeded(
                existingWindowId: 10,
                incomingWindowId: 10,
                lookupWindow: { _ in StubWindow(windowId: 10) },
                evictExistingWindowId: { _ in events.append("evict") },
                clearDisplacedAssignment: { _ in events.append("clear") },
                finalizeDisplaced: { _ in events.append("finalize") }
            )
            check(plan == nil, "same-window replacement should be a no-op")
            check(events.isEmpty, "same-window replacement should not call any hooks")
        }

        do {
            var events: [String] = []
            let plan = DisplacedWindowPlanner.planIfNeeded(
                existingWindowId: 99,
                incomingWindowId: 1,
                lookupWindow: { (_: Int) -> StubWindow? in nil },
                evictExistingWindowId: { id in events.append("evict \(id)") },
                clearDisplacedAssignment: { (_: StubWindow) in events.append("clear") },
                finalizeDisplaced: { (_: StubWindow) in events.append("finalize") }
            )
            check(plan == nil, "missing occupant lookup should not produce a plan")
            check(events == ["evict 99"], "missing lookup should still evict")
        }

        do {
            var events: [String] = []
            let plan = DisplacedWindowPlanner.planIfNeeded(
                existingWindowId: 42,
                incomingWindowId: 1,
                lookupWindow: { id in StubWindow(windowId: id) },
                evictExistingWindowId: { id in events.append("evict \(id)") },
                clearDisplacedAssignment: { win in events.append("clear \(win.windowId)") },
                finalizeDisplaced: { win in events.append("finalize \(win.windowId)") }
            )
            check(plan?.displaced.windowId == 42, "plan should contain displaced window")
            check(events == ["evict 42", "clear 42"], "planning should evict then clear assignment")
            plan?.finalize()
            check(events == ["evict 42", "clear 42", "finalize 42"], "finalize should run after planning side effects")
        }
    }
}
