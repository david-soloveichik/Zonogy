import Foundation

/// Guardrail tests for `MinimizeLoopGuard`.
enum MinimizeLoopGuardTests {
    static func run() {
        // A bare external deminiaturize (no preceding programmatic minimize) does not
        // count toward the loop threshold.
        do {
            let guardInstance = MinimizeLoopGuard()
            let activated = guardInstance.recordExternalDeminiaturize(windowId: 1)
            check(!activated, "deminiaturize without a recent programmatic minimize should not activate the guard")
            check(!guardInstance.isLoopActive, "guard should remain inactive after a bare external deminiaturize")
        }

        // A single programmatic-minimize-then-rapid-deminiaturize is suspicious but below
        // threshold; the guard does not activate yet.
        do {
            let guardInstance = MinimizeLoopGuard()
            guardInstance.recordProgrammaticMinimize(windowId: 1)
            let activated = guardInstance.recordExternalDeminiaturize(windowId: 1)
            check(!activated, "single rapid re-unminimize should not yet activate the guard")
            check(!guardInstance.isLoopActive, "guard should not be active after a single rapid re-unminimize")
        }

        // Two rapid re-unminimizes (across different windows, simulating the ping-pong)
        // cross the threshold and activate the guard.
        do {
            let guardInstance = MinimizeLoopGuard()
            guardInstance.recordProgrammaticMinimize(windowId: 1)
            _ = guardInstance.recordExternalDeminiaturize(windowId: 1)
            guardInstance.recordProgrammaticMinimize(windowId: 2)
            let activated = guardInstance.recordExternalDeminiaturize(windowId: 2)
            check(activated, "second rapid re-unminimize should activate the guard")
            check(guardInstance.isLoopActive, "guard should report active after threshold is crossed")
        }

        // A second activation while already active does not return true (it just extends
        // the active window).
        do {
            let guardInstance = MinimizeLoopGuard()
            guardInstance.recordProgrammaticMinimize(windowId: 1)
            _ = guardInstance.recordExternalDeminiaturize(windowId: 1)
            guardInstance.recordProgrammaticMinimize(windowId: 2)
            _ = guardInstance.recordExternalDeminiaturize(windowId: 2)
            // Third event while already active.
            guardInstance.recordProgrammaticMinimize(windowId: 3)
            let activated = guardInstance.recordExternalDeminiaturize(windowId: 3)
            check(!activated, "subsequent rapid re-unminimizes while already active should not re-trigger activation")
            check(guardInstance.isLoopActive, "guard should remain active")
        }
    }
}
