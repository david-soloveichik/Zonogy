/// Keeps the Launcher anchored to the current target and controls when it opens and closes.
import AppKit

extension AppController {
    /// Called when the targeted destination changes.
    /// Both the Launcher and CmdTab follow target changes: Launcher re-centers on empty tiling or
    /// floating targets and dismisses on occupied tiling targets; CmdTab re-centers on any target
    /// (empty or occupied) and dismisses only when the target screen enters full-screen pause.
    func targetedZoneDidChange(from oldDestination: TargetedZoneManager.TargetedDestination?, to newDestination: TargetedZoneManager.TargetedDestination?) {
        // Whenever the target changes for any reason, confirm the new target with a brief animation —
        // the same feedback as a gesture-modifier click. Tiling zones flash their border; a floating
        // zone's bottom-edge indicator briefly enlarges instead (and its window's border flashes when
        // it has one). Suppressed during startup (seeding) and while a caller has opted out via
        // `withTargetChangeFlashSuppressed` (e.g. creating a zone).
        if hasCompletedInitialStartup, !suppressTargetChangeFlash {
            flashCurrentTargetFeedback()
        }
        refreshCmdTabForCurrentTargetAfterTopologyChange(newDestination: newDestination)
        refreshLauncherForCurrentTargetAfterTopologyChange(newDestination: newDestination)
    }

    private func canShowLauncherOnCurrentTarget() -> Bool {
        guard let screenId = targetedScreenId() else {
            return false
        }
        return !isScreenPausedForFullScreen(screenId)
    }

    internal func enforceLauncherVisibilityAfterZoneTopologyChange(
        effectiveDestination: TargetedZoneManager.TargetedDestination?,
        reason: String
    ) {
        guard launcherController.isActive else {
            return
        }

        let shouldKeepVisible: Bool
        if case .tiled(let key) = effectiveDestination {
            shouldKeepVisible = targetedZoneManager.isZoneEmpty(key)
        } else {
            shouldKeepVisible = false
        }

        guard shouldKeepVisible else {
            launcherController.hide()
            Logger.debug("Launcher: Dismissed on \(reason) (new target is not empty tiling zone)")
            return
        }
    }

    internal func refreshLauncherForCurrentTargetAfterTopologyChange(
        newDestination: TargetedZoneManager.TargetedDestination? = nil
    ) {
        guard launcherController.isActive else {
            return
        }

        let effectiveDestination = newDestination ?? targetedZoneManager.targetedDestination

        // A non-tentative target change (arrow navigation, external placement) commits the chooser's
        // retarget by dropping its session; a tentative in-chooser retarget (the toggle) sets
        // `isApplyingTentativeChooserRetarget` so the session survives, to be rebound and restored on cancel.
        if !isApplyingTentativeChooserRetarget,
           let session = launcherRetargetSession,
           effectiveDestination != session.temporaryTarget {
            launcherRetargetSession = nil
        }

        guard let effectiveDestination else {
            launcherController.hide()
            Logger.debug("Launcher: Hidden because target cleared")
            return
        }

        if isScreenPausedForFullScreen(effectiveDestination.screenId) {
            launcherController.hide()
            Logger.debug("Launcher: Hidden because target screen is full-screen")
            return
        }

        if launcherRetargetSession?.temporaryTarget == effectiveDestination {
            launcherController.repositionToCurrentTarget()
            Logger.debug("Launcher: Repositioned for shortcut-owned target")
            return
        }

        switch effectiveDestination {
        case .floating:
            launcherController.repositionToCurrentTarget()
            Logger.debug("Launcher: Repositioned for floating target")
        case .tiled(let key):
            if targetedZoneManager.isZoneEmpty(key) {
                launcherController.repositionToCurrentTarget()
                Logger.debug("Launcher: Repositioned for empty target zone \(key.index)")
            } else if keepLauncherVisibleAcrossTargetNavigation {
                launcherController.repositionToCurrentTarget()
                Logger.debug("Launcher: Repositioned for navigation-shortcut target zone \(key.index)")
            } else {
                launcherController.hide()
                Logger.debug("Launcher: Hidden because target zone \(key.index) is occupied")
            }
        }
    }

    @discardableResult
    internal func showLauncherIfAllowed(trigger: String, autoShow: Bool = false) -> Bool {
        guard !launcherController.isActive else {
            return false
        }
        guard canShowLauncherOnCurrentTarget() else {
            Logger.debug("Launcher: Suppressed due to full-screen target (trigger: \(trigger))")
            return false
        }

        guard prepareForLauncherShow(trigger: trigger, autoShow: autoShow) else {
            return false
        }

        // An auto-shown Launcher yields to an unmanaged window that shows through a placeholder
        // beneath it; explicit opens are honored regardless (see `LauncherCoveredWindowPolicy`).
        let covered = autoShow ? unmanagedWindowsAutoShownLauncherWouldCover(at: launcherController.frameForCurrentTarget()) : []
        if !covered.isEmpty {
            let windows = covered.map { "\($0.windowNumber) (pid \($0.ownerPid))" }.joined(separator: ", ")
            Logger.debug("Launcher: Auto-show suppressed because it would cover unmanaged window(s) \(windows) (trigger: \(trigger))")
            return false
        }

        if autoShow {
            launcherController.autoShow()
        } else {
            launcherController.show()
        }
        // The Launcher shown at a floating zone targets it explicitly until it is cancelled (see
        // `launcherControllerDidCancel`); a bar that just became explicit flashes to confirm, as
        // for any gesture that selects a floating zone.
        if targetedZoneManager.markFloatingTargetExplicit(reason: "launcher-shown"),
           let screenId = targetedFloatingScreenId {
            pulseFloatingTargetFeedback(for: screenId)
        }
        // Pin the search pill highlight on the anchor zone's placeholder.
        refreshIndicators()
        return true
    }

    /// Retarget to `destination` as part of a user gesture (placeholder activation, indicator click,
    /// gesture-modifier click), then optionally open the Launcher anchored on the new target.
    /// Programmatic retargets that should not touch the Launcher use `setTargetedZone` or
    /// `applyTargetedDestination` directly instead.
    ///
    /// A double-click arrives as two gestures: the first flashes the target, the second opens the
    /// Launcher. Passing `flashTarget: false` on that second gesture confirms the target only once
    /// (it suppresses both the change-driven flash and the re-affirm flash below).
    ///
    /// Order matters: the inherited-click suppression gate must be armed *before* retargeting so a
    /// synchronous did-change callback observes the armed state. The confirmation itself is deferred
    /// to the next runloop tick (see `flashTargetFeedback`/`pulseFloatingTargetFeedback`) so it never
    /// delays this gesture. A real target change confirms via `targetedZoneDidChange` (a tiling-zone
    /// border flash or a floating-zone indicator pulse); when the gesture re-affirms the already-
    /// targeted zone no change fires, so re-fire the matching confirmation here too — so an explicit
    /// gesture always confirms its target (without double-firing).
    internal func retargetForUserGesture(
        _ destination: TargetedZoneManager.TargetedDestination,
        reason: String,
        openingLauncherWith trigger: String? = nil,
        flashTarget: Bool = true,
        afterRetarget: (() -> Void)? = nil
    ) {
        guard flashTarget else {
            withTargetChangeFlashSuppressed {
                applyUserGestureRetarget(destination, reason: reason, openingLauncherWith: trigger, afterRetarget: afterRetarget)
            }
            return
        }
        applyUserGestureRetarget(destination, reason: reason, openingLauncherWith: trigger, afterRetarget: afterRetarget)
    }

    private func applyUserGestureRetarget(
        _ destination: TargetedZoneManager.TargetedDestination,
        reason: String,
        openingLauncherWith trigger: String?,
        afterRetarget: (() -> Void)?
    ) {
        let wasAlreadyTargeted = targetedZoneManager.targetedDestination == destination
        armLauncherClickSuppressionIfNeeded(
            for: destination,
            willOpenLauncher: trigger != nil
        )
        // An explicit gesture commits any tentative chooser retarget session outright — including
        // when it re-affirms the session's current target, which fires no change event for the
        // refresh path's commit-on-change to act on.
        launcherRetargetSession = nil
        cmdTabRetargetSession = nil
        // Pointing at a floating zone targets it explicitly (see `isFloatingTargetExplicit`).
        applyTargetedDestination(destination, reason: reason, explicit: true)
        // Re-affirming the already-targeted zone fires no change event, so flash here to confirm the
        // gesture — unless flashes are suppressed (e.g. the second click of a double-click).
        if wasAlreadyTargeted, !suppressTargetChangeFlash {
            switch destination {
            case .tiled(let key):
                flashTargetFeedback(for: key)
            case .floating(let screenId):
                pulseFloatingTargetFeedback(for: screenId)
            }
        }
        afterRetarget?()
        if let trigger {
            showLauncherIfAllowed(trigger: trigger)
        }
    }

    private func armLauncherClickSuppressionIfNeeded(
        for destination: TargetedZoneManager.TargetedDestination,
        willOpenLauncher: Bool
    ) {
        let willRetargetVisibleLauncher = launcherController.isActive &&
            targetedZoneManager.targetedDestination != destination
        let willOpenHiddenLauncher = willOpenLauncher && !launcherController.isActive

        guard willRetargetVisibleLauncher || willOpenHiddenLauncher else {
            return
        }

        launcherController.armInheritedClickSuppression()
    }

    /// Auto-show Launcher if the currently targeted zone is an empty tiled zone.
    /// Called when:
    /// - A tiled zone becomes empty (window closed, minimized, or moved away)
    /// - After a zone is added
    /// - After clear/reset zones shortcut empties zones
    /// - Zone navigation is released over an empty tiling zone
    /// - Only when the "Auto-show Launcher for empty tiling zones" preference is enabled
    internal func autoShowLauncherIfEmptyTargetedTiledZone() {
        guard autoShowLauncherForEmptyZonesEnabled,
              !suppressLauncherAutoShow,
              !launcherController.isActive,
              case .tiled(let targetedKey) = targetedZoneManager.targetedDestination,
              targetedZoneManager.isZoneEmpty(targetedKey) else {
            return
        }

        guard canShowLauncherOnCurrentTarget() else {
            Logger.debug("Launcher: Skipping auto-show because target screen is full-screen")
            return
        }

        if showLauncherIfAllowed(trigger: "auto-show-empty-targeted-zone", autoShow: true) {
            Logger.debug("Launcher: Auto-shown for empty zone \(targetedKey.index)")
        }
    }

    /// Runs `body` with the Launcher's empty-zone auto-show suppressed, restoring the prior state after.
    func withLauncherAutoShowSuppressed(_ body: () -> Void) {
        let previous = suppressLauncherAutoShow
        suppressLauncherAutoShow = true
        defer { suppressLauncherAutoShow = previous }
        body()
    }

    /// Floating counterpart for zone-navigation commits only: releasing the gesture over an empty
    /// floating zone shows the Launcher there, honoring the same auto-show preference. Passive
    /// retargets to a floating zone (occupant minimized, target repair) deliberately do not
    /// auto-show.
    internal func autoShowLauncherIfEmptyTargetedFloatingZone() {
        guard autoShowLauncherForEmptyZonesEnabled,
              !launcherController.isActive,
              case .floating(let screenId) = targetedZoneManager.targetedDestination,
              floatingZoneOccupant(on: screenId) == nil else {
            return
        }

        guard canShowLauncherOnCurrentTarget() else {
            Logger.debug("Launcher: Skipping auto-show because target screen is full-screen")
            return
        }

        if showLauncherIfAllowed(trigger: "auto-show-empty-targeted-floating-zone", autoShow: true) {
            Logger.debug("Launcher: Auto-shown for empty floating zone on screen \(screenContextStore.loggingIndex(for: screenId))")
        }
    }

    /// Retargets to `zoneKey` and shows the Launcher synchronously — without touching zone
    /// bookkeeping — ahead of a multi-step operation (AX minimize, bulk clear) that would
    /// otherwise delay the Launcher appearing. Same-target `setTargetedZone` fires no
    /// did-change callback, so nothing hides the Launcher during the operation even though
    /// the target zone may still be briefly occupied. If the anticipated emptying never lands
    /// (e.g., app declines AX minimize), the Launcher stays up over the durably-targeted zone
    /// — acceptable since the user can Escape to dismiss.
    internal func optimisticallyShowLauncher(targetingZone zoneKey: ZoneKey, reason: String) {
        guard autoShowLauncherForEmptyZonesEnabled,
              !launcherController.isActive else {
            return
        }

        if isScreenPausedForFullScreen(zoneKey.screenId) {
            Logger.debug("Launcher: Skipping optimistic auto-show because target screen is full-screen")
            return
        }

        targetedZoneManager.setTargetedZone(zoneKey, reason: reason)

        if showLauncherIfAllowed(trigger: reason, autoShow: true) {
            Logger.debug("Launcher: Optimistically auto-shown for zone \(zoneKey.index) (reason: \(reason))")
        }
    }

    /// Wrapper that derives the zone key from a managed window, for the Cmd-M / Control-Cmd-M paths.
    internal func optimisticallyShowLauncherForMinimize(_ managed: ManagedWindow, reason: String) {
        guard let zoneIndex = managed.zoneIndex,
              let screenId = managed.screenDisplayId ?? detectScreenId(for: managed) else {
            return
        }
        optimisticallyShowLauncher(targetingZone: ZoneKey(screenId: screenId, index: zoneIndex), reason: reason)
    }

    /// Focus moved to a window in a zone while the Launcher was open: the user has left it, which
    /// cancels it like Escape does (see `launcherControllerDidCancel`). An auto-shown Launcher
    /// ignores focus shifts during its grace period (macOS auto-focus after a close or minimize).
    internal func cancelLauncherForFocusShift() {
        guard launcherController.isActive, !launcherController.isInAutoShowGracePeriod else { return }
        launcherController.cancel()
    }

    internal func toggleOpenLauncherShortcutTargetIfNeeded(reason: String) {
        guard let resolution = resolvedRepeatedLauncherShortcutTargetUsingActiveWindow(
            existingSession: launcherRetargetSession
        ) else {
            return
        }

        launcherRetargetSession = TemporaryRetargetSession(
            originalTarget: resolution.originalTarget,
            temporaryTarget: resolution.nextTarget
        )

        applyTargetedDestination(resolution.nextTarget, reason: reason)
    }

    internal func beginLauncherShortcutRetargetSessionIfNeeded(reason: String) {
        let currentTarget = targetedZoneManager.targetedDestination
        let resolvedTarget = resolvedInitialLauncherShortcutTargetUsingActiveWindow()

        guard let temporaryTarget = resolvedTarget,
              temporaryTarget != currentTarget else {
            return
        }

        if isScreenPausedForFullScreen(temporaryTarget.screenId) {
            Logger.debug("Launcher: Skipping shortcut retarget because resolved screen is full-screen")
            return
        }

        launcherRetargetSession = TemporaryRetargetSession(
            originalTarget: currentTarget,
            temporaryTarget: temporaryTarget
        )
        applyTargetedDestination(temporaryTarget, reason: reason)
    }

    internal func restoreLauncherOriginalTargetIfNeeded(reason: String) {
        guard let session = launcherRetargetSession else {
            return
        }

        launcherRetargetSession = nil

        guard session.shouldRestoreOriginalTarget(
            currentTarget: targetedZoneManager.targetedDestination
        ) else {
            return
        }

        applyTargetedDestination(session.originalTarget, reason: reason)
    }

    private func prepareForLauncherShow(trigger: String, autoShow: Bool) -> Bool {
        guard cmdTabController.isActive else {
            return true
        }

        if autoShow {
            Logger.debug("Launcher: Suppressed because CmdTab is visible (trigger: \(trigger))")
            return false
        }

        Logger.debug("Launcher: Dismissing CmdTab before show (trigger: \(trigger))")
        cmdTabController.hideForExternalInterruption()
        return true
    }
}
