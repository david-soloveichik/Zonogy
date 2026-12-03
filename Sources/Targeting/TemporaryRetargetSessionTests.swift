/// Guardrail tests for temporary-retarget session restoration semantics.
enum TemporaryRetargetSessionTests {
    static func run() {
        let originalTarget = TargetedZoneManager.TargetedDestination.tiled(
            ZoneKey(screenId: 1, index: 1)
        )
        let temporaryTarget = TargetedZoneManager.TargetedDestination.tiled(
            ZoneKey(screenId: 1, index: 2)
        )
        let laterTarget = TargetedZoneManager.TargetedDestination.tiled(
            ZoneKey(screenId: 1, index: 3)
        )
        let session = TemporaryRetargetSession(
            originalTarget: originalTarget,
            temporaryTarget: temporaryTarget
        )
        let nilOriginSession = TemporaryRetargetSession(
            originalTarget: nil,
            temporaryTarget: temporaryTarget
        )
        let sameTargetSession = TemporaryRetargetSession(
            originalTarget: originalTarget,
            temporaryTarget: originalTarget
        )

        check(
            session.shouldRestoreOriginalTarget(currentTarget: temporaryTarget),
            "restoration should proceed while the temporary target remains current"
        )
        check(
            !session.shouldRestoreOriginalTarget(currentTarget: laterTarget),
            "restoration should refuse to overwrite a newer target"
        )
        check(
            !session.shouldRestoreOriginalTarget(currentTarget: nil),
            "cleared current target should not restore a stale temporary session"
        )
        check(
            nilOriginSession.shouldRestoreOriginalTarget(currentTarget: temporaryTarget),
            "restoration should still proceed when the original target was nil"
        )
        check(
            sameTargetSession.shouldRestoreOriginalTarget(currentTarget: originalTarget),
            "restoration should still proceed when the shortcut-owned target is the original target"
        )
    }
}
