import Foundation

/// Runs the lightweight guardrail tests triggered by the `--self-test` flag (debug builds only).
///
/// Guardrail tests are intentionally limited to *pure, deterministic* logic (geometry/policy/selection).
/// They should not depend on Accessibility permissions, timing, the window server, or any other OS state.
/// Each suite is an enum whose `run()` reports problems through `check` and `fail`; add new suites to
/// `suites`.
enum GuardrailTests {
    private static let suites: [() -> Void] = [
        DisplacedWindowPlannerTests.run,
        SingleOccupantReplacementTests.run,
        MinimizeLoopGuardTests.run,
        SpuriousDestroyPolicyTests.run,
        NativeTabReplacementPolicyTests.run,
        WindowPlacementManagerNoOpPlacementTests.run,
        ManualDragGatePolicyTests.run,
        GestureModifierTapsTests.run,
        CoordinateConversionTests.run,
        FrameRetryPolicyTests.run,
        FrameRestoreWatchTests.run,
        ZoneLayoutTests.run,
        ZoneResizeHandleGeometryTests.run,
        ZoneResizeHandleVisibilityPolicyTests.run,
        EdgePillDropRescuePolicyTests.run,
        ExternalDragSessionTrackerTests.run,
        ZoneNavigationBorrowedActionTests.run,
        EdgeIndicatorHoverExitPolicyTests.run,
        WindowOcclusionPolicyTests.run,
        PlaceholderPassThroughPolicyTests.run,
        DesktopChangeEventFilterTests.run,
        FloatingZoneOverlapPolicyTests.run,
        DisplayFillPolicyTests.run,
        FullScreenPlacementPolicyTests.run,
        FullScreenVisibilityPolicyTests.run,
        EdgePillDragPolicyTests.run,
        UnmanagedWindowEdgeDragPolicyTests.run,
        CursorDrivenZoneDropPolicyTests.run,
        PlaceholderExternalDragPolicyTests.run,
        ZoneControllerTests.run,
        ZoneCollapsePlannerTests.run,
        ZoneShortcutRemovalPolicyTests.run,
        ShortcutHoldPolicyTests.run,
        ZoneOccupancyReconcilerTests.run,
        PendingPrunedWindowStoreTests.run,
        ManagedWindowRecencyOrderTests.run,
        TargetedZoneManagerTests.run,
        ZoneNavigationTests.run,
        ZoneNavigationChordPolicyTests.run,
        ActiveWindowTriggeredTargetPolicyTests.run,
        ActiveWindowTargetResolverTests.run,
        FocusedWindowToggleTargetPolicyTests.run,
        TemporaryRetargetSessionTests.run,
        LauncherShortcutTargetPolicyTests.run,
        CmdTabTemporaryTargetPolicyTests.run,
        CmdTabInitialSelectionPolicyTests.run,
        RecentUserMinimizeMarksTests.run,
        LauncherWindowItemTests.run,
        LauncherCoveredWindowPolicyTests.run,
        ActiveFitPolicyTests.run,
        AXElementArrayDecodingTests.run,
        ActiveFitRevealStatePolicyTests.run,
        StickyResizeFramePolicyTests.run,
        WindowSelfResizePolicyTests.run,
        WidthPreservingFramePolicyTests.run,
        ApplicationExceptionPolicyTests.run,
        WindowManagementCriteriaTests.run,
        WindowManagementDiagnosisTests.run,
        ExceptionsPreferencesEntryTests.run,
        ExceptionsConfigurationStoreTests.run,
        StickyResizePreferencesStoreTests.run,
        SecondsPreferenceTests.run,
        DebugPreferencesStoreTests.run,
        TourProgressStoreTests.run,
        DockPatchControllerTests.run,
        TilingLayerLedgerTests.run,
        TimeTravelLogCaptureTests.run,
        LogLineFormatterTests.run,
        ModifierCombinationPreferencesTests.run,
        ShortcutActionModifierRequirementTests.run,
        ShortcutConflictsTests.run,
        DockMenusBehaviorPreferencesStoreTests.run,
        DockLocationTests.run,
        CmdTabBehaviorPreferencesStoreTests.run,
        LauncherBehaviorPreferencesStoreTests.run,
        SubsequenceMatcherTests.run,
        LaunchItemTests.run,
        LauncherRowRankingTests.run,
        PreferredWindowSelectionTests.run,
        SwitcherWindowTitleTests.run,
        WinShotSnapshotOccupancySignatureTests.run,
        WinShotStickyResizeSnapshotMappingTests.run,
        WinShotChooserViewTests.run,
        WinShotChooserInitialSelectionPolicyTests.run,
        WinShotChooserCyclePolicyTests.run,
        WinShotChooserSelectionRestorePolicyTests.run,
        WinShotPreferencesStoreTests.run,
        WinShotAutoSavePlanTests.run,
        WinShotLastActivePolicyTests.run,
        WinShotSnapshotOccupantOrderTests.run,
        WinShotThumbnailTests.run,
        WinShotGapLayoutTests.run,
        WinShotSnapshotRetargetingTests.run,
        WinShotDisplayMergePolicyTests.run,
    ]

    /// Failed checks so far in this run.
    fileprivate static var failureCount = 0

    /// Runs every suite, printing each failure with its file and line; returns whether all passed.
    static func runAll() -> Bool {
        suites.forEach { $0() }
        print(failureCount == 0
            ? "GuardrailTests: all \(suites.count) suites passed"
            : "GuardrailTests: \(failureCount) checks failed")
        return failureCount == 0
    }
}

/// Fails the running guardrail suite unless `condition` holds, printing `message` with the file and
/// line of the call.
func check(
    _ condition: @autoclosure () -> Bool,
    _ message: @autoclosure () -> String,
    file: StaticString = #fileID,
    line: UInt = #line
) {
    if !condition() {
        fail(message(), file: file, line: line)
    }
}

/// Fails the running guardrail suite, printing `message` with the file and line of the call.
func fail(_ message: String, file: StaticString = #fileID, line: UInt = #line) {
    GuardrailTests.failureCount += 1
    print("\(file):\(line): \(message)")
}
