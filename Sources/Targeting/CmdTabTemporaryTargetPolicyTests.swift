/// Guardrail tests for CmdTab temporary-target restoration decisions.
enum CmdTabTemporaryTargetPolicyTests {
    static func run() {
        check(
            CmdTabTemporaryTargetPolicy.shouldRestoreOriginalTarget(after: .cancelled),
            "cancelled CmdTab sessions should restore the original target"
        )
        check(
            CmdTabTemporaryTargetPolicy.shouldRestoreOriginalTarget(after: .activatedExistingWindow),
            "activating an already-open window should restore the original target"
        )
        check(
            !CmdTabTemporaryTargetPolicy.shouldRestoreOriginalTarget(after: .placedOrOpenedWindow),
            "placing or opening a window should keep the temporary target"
        )
        check(
            !CmdTabTemporaryTargetPolicy.shouldRestoreOriginalTarget(after: .interrupted),
            "external interruptions should not restore over a newer target"
        )
        check(
            CmdTabTemporaryTargetPolicy.shouldRestoreOriginalTarget(after: .selectedVanishedWindow),
            "selecting a vanished window places nothing, so the original target should be restored"
        )

        // Selection classification mirrors the performed action one-to-one.
        func outcome(_ action: CmdTabTemporaryTargetPolicy.SelectionAction) -> CmdTabTemporaryTargetPolicy.Outcome {
            CmdTabTemporaryTargetPolicy.outcomeForSelection(action: action)
        }
        check(outcome(.activatedInPlace) == .activatedExistingWindow, "an in-place activation restores the original target")
        check(outcome(.placed) == .placedOrOpenedWindow, "a placement (unminimize, or a window parked behind full screen) keeps the temporary target")
        check(outcome(.selectionUntracked) == .selectedVanishedWindow, "an untracked selection places nothing, so the original target is restored")
        check(outcome(.ignored) == .selectedVanishedWindow, "an ignored selection places nothing, so the original target is restored")
    }
}
