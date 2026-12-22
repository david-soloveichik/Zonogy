import Foundation
import AppKit

/// Dispatches global hotkey actions (add/remove zone, targeting, minimize, Launcher, etc.).
extension AppController {
    internal func triggerShortcut(_ action: HotkeyService.Action) {
        // Deferred out of the Carbon hotkey handler through the same channel as the event taps'
        // actions, so a hotkey and a chooser chord pressed in quick succession act in that order.
        MainRunLoop.perform { [weak self] in
            guard let self = self else { return }
            // Toggle Destination does nothing during a window drag, whose drop decides the target. (A
            // Caps Lock tap mapped as docs/karabiner-elements.md suggests sends a tap of the gesture
            // modifiers, which switches the drag mode, and then this shortcut.)
            if action == .toggleTargetZoneWithFocusedWindow, self.windowController.currentDraggingWindowId != nil {
                return
            }
            // Any global shortcut firing mid zone-navigation (zone add/remove/clear, retargeting,
            // etc.) can invalidate the snapshot the circle is navigating; drop the gesture rather
            // than let a later commit act on stale zones. (The gesture's own keys are swallowed by
            // its interceptor and never reach here.) The time-travel debug capture is exempt: it
            // changes no zone state, and cancelling would perturb the input state being captured.
            if action != .captureTimeTravelLogs {
                self.zoneNavigationInterceptor.resetEngagement()
                self.cancelZoneNavigation(reason: "hotkey-\(action)")
                // A new shortcut invalidates whatever pair a still-held chord was completing.
                self.cancelShortcutHoldFollowUp(reason: "hotkey-\(action)")
            }
            switch action {
            case .addZone:
                self.addZone()
            case .removeZone:
                self.performShortcutZoneRemoval(on: self.activeScreenId())
            case .collapseToOneZone:
                self.collapseToOneZoneShortcut()
            case .captureTimeTravelLogs:
                self.captureTimeTravelLogs(triggerReason: "shortcut")
            case .clearOrResetZones:
                self.armShortcutHoldFollowUp(action: action, outcome: self.clearOrResetZones())
            case .clearOrResetZonesAtCursor:
                self.armShortcutHoldFollowUp(action: action, outcome: self.clearOrResetZonesAtCursor())
            case .toggleTargetZoneWithFocusedWindow:
                self.toggleTargetZoneWithFocusedWindow()
            case .moveFocusedWindowToTargetZone:
                self.moveFocusedWindowToTargetZone()
            case .minimizeActiveWindow:
                // If Launcher is open and targeting a tiled zone, remove that zone instead.
                // If only 1 zone on screen, just hide Launcher (don't enter UnderCovers).
                // (That press already performed the pair's second kind of action, so it arms
                // no hold follow-up.)
                if self.launcherController.isActive {
                    self.launcherControllerDidRequestRemoveZone(self.launcherController)
                } else {
                    self.armShortcutHoldFollowUp(action: action, outcome: self.minimizeActiveWindow())
                }
            case .minimizeWindowOrRemoveZoneAtCursor:
                self.armShortcutHoldFollowUp(action: action, outcome: self.minimizeWindowOrRemoveZoneAtCursor())
            case .saveWinShotSnapshot:
                self.saveWinShotSnapshot()
            case .showWinShotChooser:
                self.showWinShotChooser()
            case .showLauncher:
                self.showLauncher()
            }
        }
    }

    internal func showLauncher() {
        if launcherController.isActive {
            toggleOpenLauncherShortcutTargetIfNeeded(reason: "shortcut-retarget-open-launcher")
            return
        }

        if cmdTabController.isActive {
            // Transition from CmdTab to Launcher: keep the target where CmdTab had it and
            // inherit CmdTab's retarget session so Launcher cancel restores the pre-CmdTab target.
            let inheritedSession = cmdTabRetargetSession
            cmdTabController.hideForExternalInterruption()
            launcherRetargetSession = inheritedSession
            showLauncherIfAllowed(trigger: "shortcut-show-launcher-from-cmdtab")
            return
        }

        beginLauncherShortcutRetargetSessionIfNeeded(reason: "shortcut-retarget-before-open-launcher")
        showLauncherIfAllowed(trigger: "shortcut-show-launcher")
    }

    private func captureTimeTravelLogs(triggerReason: String) {
        Logger.debug("Time-travel log capture requested (reason: \(triggerReason))")
        TimeTravelLogCapture.capture { success in
            if success {
                Logger.debug("Time-travel logs captured at \(TimeTravelLogCapture.outputPath) (reason: \(triggerReason))")
                TransientMessageOverlay.shared.show(
                    title: "Time travel log saved",
                    body: TimeTravelLogCapture.outputPath
                )
            } else {
                Logger.error("Time-travel log capture failed (reason: \(triggerReason))")
            }
        }
    }

    // MARK: - Shortcut Zone Removal (Control-Cmd-[minus])

    private func performShortcutZoneRemoval(on screenId: CGDirectDisplayID) {
        guard let context = screenContexts[screenId] else { return }
        let zones = context.zoneController.allZones
        guard zones.count > 1 || floatingZoneOccupant(on: screenId) != nil else { return }

        let focusedWindowId = managedWindowForFrontmostApplication(logPrefix: "remove zone")?.window.windowId
        if minimizeFloatingWindowIfNeeded(
            on: screenId,
            tiledOccupants: zones.map(\.occupantWindowId),
            focusedWindowId: focusedWindowId
        ) {
            syncWindowsToZones()
            return
        }

        guard zones.count > 1,
              let removalIndex = zoneIndexForShortcutRemoval(in: context, focusedWindowId: focusedWindowId) else { return }
        logShortcutZoneRemoval(screenId: screenId, removalIndex: removalIndex)
        _ = performRemoveZone(at: removalIndex, on: screenId, announce: true)
    }

    /// Minus checks the current layout. Collapse checks the final layout, so it includes
    /// that last press of minus. The caller syncs after any tiling changes.
    private func minimizeFloatingWindowIfNeeded(
        on screenId: CGDirectDisplayID,
        tiledOccupants: [Int?],
        focusedWindowId: Int?
    ) -> Bool {
        guard let focusedWindowId,
              tiledOccupants == [focusedWindowId],
              let floating = floatingZoneOccupant(on: screenId) else { return false }

        let reason = "empty-floating-zone"
        performProgrammaticMinimizeCleanup(floating, reason: reason)
        scheduleMinimizeVerification(windowId: floating.windowId, reason: reason)
        return true
    }

    private func logShortcutZoneRemoval(screenId: CGDirectDisplayID, removalIndex: Int) {
        if let context = screenContexts[screenId],
           let zone = context.zoneController.zone(at: removalIndex) {
            let targetedMatch = (targetedZoneKey?.screenId == screenId) && (targetedZoneKey?.index == removalIndex)
            let screenIndex = screenContextStore.loggingIndex(for: screenId)
            Logger.debug(
                "Shortcut remove about to remove zone \(removalIndex) on \(context.descriptor.localizedName) " +
                "[\(screenIndex)] (empty: \(zone.isEmpty), targeted: \(targetedMatch), window: \(zone.occupantWindowId.map(String.init) ?? "none"))"
            )
        } else {
            let screenIndex = screenContextStore.loggingIndex(for: screenId)
            Logger.debug("Shortcut remove selected zone \(removalIndex) on screen \(screenIndex), but zone details unavailable")
        }
    }

    private func zoneIndexForShortcutRemoval(in context: ScreenContext, focusedWindowId: Int?) -> Int? {
        let screenId = context.descriptor.displayId
        let zones = context.zoneController.allZones
        let activeIndices = activeZoneIndices(in: context, focusedWindowId: focusedWindowId)
        let activeList = activeIndices.sorted()
        Logger.debug(
            "Shortcut remove evaluating screen \(context.descriptor.localizedName) [screen \(screenContextStore.loggingIndex(for: screenId))] " +
            "with active zone indices: \(activeList)"
        )

        let targetedIndex: Int?
        if let targetedKey = targetedZoneKey, targetedKey.screenId == screenId {
            targetedIndex = targetedKey.index
        } else {
            targetedIndex = nil
        }

        let zoneSnapshots = zones.map { zone in
            ZoneShortcutRemovalPolicy.ZoneSnapshot(
                index: zone.index,
                isEmpty: zone.isEmpty,
                occupantWindowId: zone.occupantWindowId
            )
        }
        let orderedCandidates = ZoneShortcutRemovalPolicy.orderedCandidates(
            zones: zoneSnapshots,
            protectedIndices: activeIndices,
            targetedIndex: targetedIndex
        )

        guard !orderedCandidates.isEmpty else {
            Logger.debug(
                "Shortcut remove found no removable zones on \(context.descriptor.localizedName) " +
                "[screen \(screenContextStore.loggingIndex(for: screenId))] (active zones: \(activeList), total zones: \(zones.count))"
            )
            return nil
        }

        let description = orderedCandidates.compactMap { candidate -> String? in
            let priority = ZoneShortcutRemovalPolicy.priorityKey(for: candidate, targetedIndex: targetedIndex)
            let targetedFlag = (targetedIndex == candidate.index)
            return "zone \(candidate.index){empty:\(candidate.isEmpty), targeted:\(targetedFlag), window:\(candidate.occupantWindowId.map(String.init) ?? "none"), priority:\(priority)}"
        }.joined(separator: ", ")

        if let selected = orderedCandidates.first {
            Logger.debug(
                "Shortcut remove selected zone \(selected.index) on \(context.descriptor.localizedName) " +
                "[screen \(screenContextStore.loggingIndex(for: screenId))] from candidates [\(description)]"
            )
            return selected.index
        } else {
            Logger.debug(
                "Shortcut remove unable to choose among candidates on \(context.descriptor.localizedName) " +
                "[screen \(screenContextStore.loggingIndex(for: screenId))], descriptions: [\(description)]"
            )
            return nil
        }
    }

    // MARK: - Shortcut Collapse To One Zone (Control-Cmd-0)

    private func collapseToOneZoneShortcut() {
        collapseToOneZone(
            withActiveWindow: managedWindowForFrontmostApplication(logPrefix: "collapseToOneZone")?.window,
            on: activeScreenId()
        )
    }

    /// Control-Cmd-0 with `focused` as the active managed window, if any: collapses `screenId` to
    /// one tiling zone, or, when `focused` floats, its own display, promoting it.
    internal func collapseToOneZone(withActiveWindow focused: ManagedWindow?, on screenId: CGDirectDisplayID) {
        if let focused, focused.isInFloatingZone,
           let floatingScreenId = screenOrder.first(where: { floatingZoneOccupant(on: $0)?.windowId == focused.windowId }) {
            collapseToOneZone(promoting: focused, on: floatingScreenId, reason: "collapse-floating-active")
            return
        }

        guard let context = screenContexts[screenId] else {
            return
        }

        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug("Shortcut collapse to one zone started on screen \(screenIndex)")

        guard collapseToOneZone(on: screenId, focusedWindowId: focused?.windowId) else {
            // Already collapsed as far as policy allows (typically a single zone). The press still
            // reads as "reset this display's tiling", so perform the part of a collapse that remains
            // meaningful: return this display's manually resized windows to their zone frames,
            // forgetting any sizes Sticky Resize remembered — just as dropping a window back into
            // its own zone does. Snap before clearing: clearing also drops the detached flag the
            // snap keys off. Windows on other displays are left alone.
            Logger.debug(
                "Shortcut collapse to one zone on screen \(screenIndex): no removable zone; " +
                "snapping manually resized windows back to their zone frames"
            )
            for windowId in context.zoneController.allZones.compactMap(\.occupantWindowId) {
                snapManuallyResizedWindowBackToZoneIfNeeded(windowId: windowId, reason: "collapse-to-one-zone")
            }
            clearRememberedManualResizeSizes(on: screenId, reason: "collapse-to-one-zone")
            refreshResizeHandles()
            return
        }
    }

    /// Returns whether the tiling layout changed. Minimizing just the floating window still
    /// leaves the shortcut's single-zone size reset to the caller.
    @discardableResult
    internal func collapseToOneZone(on screenId: CGDirectDisplayID, focusedWindowId: Int?) -> Bool {
        guard let context = screenContexts[screenId] else {
            return false
        }
        let zones = context.zoneController.allZones.sorted { $0.index < $1.index }
        let protectedIndices = activeZoneIndices(in: context, focusedWindowId: focusedWindowId)
        let protectedWindowIds = Set(zones.compactMap { zone in
            protectedIndices.contains(zone.index) ? zone.occupantWindowId : nil
        })
        let targetedIndex = targetedZoneKey?.screenId == screenId ? targetedZoneKey?.index : nil
        let plan = ZoneCollapsePlanner.plan(
            zones: zones.map { ZoneCollapsePlanner.ZoneSnapshot(index: $0.index, occupantWindowId: $0.occupantWindowId) },
            protectedWindowIds: protectedWindowIds,
            targetedIndex: targetedIndex
        )
        let minimizedFloating = minimizeFloatingWindowIfNeeded(
            on: screenId,
            tiledOccupants: plan.finalZones.map(\.occupantWindowId),
            focusedWindowId: focusedWindowId
        )
        guard plan.finalZones.count < zones.count else {
            if minimizedFloating { syncWindowsToZones() }
            return false
        }
        applyShortcutCollapsePlan(plan, on: screenId, initialTargetedIndex: targetedIndex)
        return true
    }

    private func applyShortcutCollapsePlan(
        _ plan: ZoneCollapsePlanner.Plan,
        on screenId: CGDirectDisplayID,
        initialTargetedIndex: Int?
    ) {
        guard let context = screenContexts[screenId] else {
            return
        }

        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug(
            "Shortcut collapse applying plan on screen \(screenIndex): " +
            "final zone count \(plan.finalZones.count), removed windows \(plan.removedWindowIds)"
        )

        cancelZoneNavigationForTopologyChange(reason: "collapse-to-one-zone")
        endUnderCovers(on: screenId, reason: "collapse-to-one-zone", recreatePlaceholders: false)
        clearRememberedManualResizeSizes(on: screenId, reason: "collapse-to-one-zone")
        placeholderCoordinator.clearPlaceholdersForScreen(screenId)
        windowController.cancelAllAccessibilityFrameRetries()
        context.zoneController.replaceZones(withOccupants: plan.finalZones.map(\.occupantWindowId))

        let fallbackTargetDestination: TargetedZoneManager.TargetedDestination? = {
            guard initialTargetedIndex != nil, plan.finalTargetIndex == nil else {
                return nil
            }
            return targetedZoneManager.preferredRetargetDestination(preferredSameScreenId: screenId)
        }()

        var windowsToMinimize: [ManagedWindow] = []
        for windowId in plan.removedWindowIds {
            guard let managed = windowController.window(withId: windowId) else {
                Logger.debug("Shortcut collapse skipped missing window \(windowId)")
                continue
            }
            windowsToMinimize.append(managed)
        }

        bulkProgrammaticMinimize(windowsToMinimize, reason: "collapse-to-one-zone") { managed in
            clearManagedWindowZone(managed)
        }

        syncWindowsToZones()
        activeFitRefreshAfterZoneTopologyChange(on: screenId, reason: "collapse-to-one-zone")
        applyShortcutCollapseTargetOutcome(
            on: screenId,
            initialTargetedIndex: initialTargetedIndex,
            finalTargetIndex: plan.finalTargetIndex,
            fallbackDestination: fallbackTargetDestination
        )
        enforceLauncherVisibilityAfterZoneTopologyChange(
            effectiveDestination: targetedZoneManager.targetedDestination,
            reason: "collapse-to-one-zone"
        )
        refreshLauncherForCurrentTargetAfterTopologyChange()

        if let updatedContext = screenContexts[screenId] {
            Logger.debug(
                "Shortcut collapse to one zone finished on screen \(screenIndex) " +
                "with \(updatedContext.zoneController.allZones.count) zone(s)"
            )
        }
    }

    private func applyShortcutCollapseTargetOutcome(
        on screenId: CGDirectDisplayID,
        initialTargetedIndex: Int?,
        finalTargetIndex: Int?,
        fallbackDestination: TargetedZoneManager.TargetedDestination?
    ) {
        guard initialTargetedIndex != nil else {
            return
        }

        if let finalTargetIndex {
            applyTargetedDestination(
                .tiled(ZoneKey(screenId: screenId, index: finalTargetIndex)),
                reason: "collapse-to-one-zone"
            )
            return
        }

        if let fallbackDestination {
            applyTargetedDestination(fallbackDestination, reason: "collapse-to-one-zone")
        } else if let destination = targetedZoneManager.preferredRetargetDestination(preferredSameScreenId: screenId) {
            applyTargetedDestination(destination, reason: "collapse-to-one-zone")
        } else {
            targetedZoneManager.ensureTargetedZone(reason: "collapse-to-one-zone")
        }
    }

    // MARK: - Collapse Promoting a Floating Window (Control-Cmd-0 variant)

    /// Collapses `screenId` to a single tiling zone holding `floatingWindow`, that display's
    /// floating-zone occupant (or a former one that just came back, not placed yet), and minimizes
    /// its tiled windows: Control-Cmd-0 with the floating window active, and the reaction to a
    /// floating window filling its display.
    internal func collapseToOneZone(promoting floatingWindow: ManagedWindow, on screenId: CGDirectDisplayID, reason: String) {
        guard let context = screenContexts[screenId] else {
            return
        }

        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        let zones = context.zoneController.allZones.sorted { $0.index < $1.index }
        let plan = ZoneCollapsePlanner.planWithFloatingPromotion(
            zones: zones.map { ZoneCollapsePlanner.ZoneSnapshot(index: $0.index, occupantWindowId: $0.occupantWindowId) },
            floatingWindowId: floatingWindow.windowId
        )

        Logger.debug(
            "Collapse to one zone (\(reason)) on screen \(screenIndex): " +
            "promote floating window \(floatingWindow.windowId) to zone 1, minimize tiled windows \(plan.removedWindowIds)"
        )

        let preCollapseTargetWasOnThisDisplay = targetedZoneManager.targetedDestination?.screenId == screenId
        cancelZoneNavigationForTopologyChange(reason: reason)
        endUnderCovers(on: screenId, reason: reason, recreatePlaceholders: false)
        clearRememberedManualResizeSizes(on: screenId, reason: reason)
        placeholderCoordinator.clearPlaceholdersForScreen(screenId)
        windowController.cancelAllAccessibilityFrameRetries()

        // Collapse the topology to a single empty tiling zone before minimizing so
        // surviving placeholders/frames don't briefly render at the pre-collapse layout.
        context.zoneController.replaceZones(withOccupants: [nil])

        let windowsToMinimize: [ManagedWindow] = plan.removedWindowIds.compactMap { windowController.window(withId: $0) }
        bulkProgrammaticMinimize(windowsToMinimize, reason: reason) { managed in
            clearManagedWindowZone(managed)
        }

        // Move the floating window into tiling zone 1 via the standard placement pipeline so
        // floating-zone bookkeeping, frame retargeting, and activation all stay consistent.
        // Collapse is carved out of the move rule: it expresses focus on THIS display, so a
        // target that was here must not advance to another display when zone 1 fills — it
        // settles on this display's floating zone (now empty), per the spec's collapse rule.
        // A target on another display was uninvolved and stays put.
        let zone1Key = ZoneKey(screenId: screenId, index: 1)
        windowPlacementManager.placeWindow(
            floatingWindow,
            into: .tiled(zone1Key),
            reason: reason,
            retargetAfterFill: false
        )
        if preCollapseTargetWasOnThisDisplay {
            targetedZoneManager.setFloatingTarget(on: screenId, reason: reason)
        } else {
            // The collapse may have removed the zone a stale target pointed at; repair if so.
            targetedZoneManager.ensureTargetedZone(reason: reason)
        }

        syncWindowsToZones()
        activeFitRefreshAfterZoneTopologyChange(on: screenId, reason: reason)

        enforceLauncherVisibilityAfterZoneTopologyChange(
            effectiveDestination: targetedZoneManager.targetedDestination,
            reason: reason
        )
        refreshLauncherForCurrentTargetAfterTopologyChange()

        if let updatedContext = screenContexts[screenId] {
            Logger.debug(
                "Collapse to one zone (\(reason)) finished on screen \(screenIndex) " +
                "with \(updatedContext.zoneController.allZones.count) zone(s)"
            )
        }
    }

    // MARK: - Active Zone Detection (used by shortcut removal/collapse)

    private func activeZoneIndices(in context: ScreenContext, focusedWindowId: Int?) -> Set<Int> {
        let screenId = context.descriptor.displayId
        let screenName = context.descriptor.localizedName

        if let focusedWindowId, let zone = context.zoneController.zoneForWindow(windowId: focusedWindowId) {
            Logger.debug(
                "activeZoneIndices: using focused window \(focusedWindowId) -> zone \(zone.index) on \(screenName) [screen \(screenContextStore.loggingIndex(for: screenId))]"
            )
            return [zone.index]
        }

        if let lastPid = lastActiveApplicationPid,
           let managed = windowController.focusedWindowIfTracked(pid: lastPid),
           let zoneIndex = managed.zoneIndex,
           let managedScreenId = managed.screenDisplayId ?? detectScreenId(for: managed),
           managedScreenId == screenId {
            Logger.debug(
                "activeZoneIndices: using last active pid \(lastPid) -> zone \(zoneIndex) on \(screenName) [screen \(screenContextStore.loggingIndex(for: screenId))]"
            )
            return [zoneIndex]
        }

        var candidatePids: Set<pid_t> = []
        if let frontmostPid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           frontmostPid != getpid() {
            candidatePids.insert(frontmostPid)
        }
        if let lastPid = lastActiveApplicationPid,
           lastPid != getpid() {
            candidatePids.insert(lastPid)
        }

        var indices: Set<Int> = []
        for zone in context.zoneController.allZones {
            guard let windowId = zone.occupantWindowId,
                  let managedWindow = windowController.window(withId: windowId),
                  (managedWindow.screenDisplayId ?? detectScreenId(for: managedWindow)) == screenId else {
                if let windowId = zone.occupantWindowId,
                   let managedWindow = windowController.window(withId: windowId) {
                    let hasScreen = (managedWindow.screenDisplayId ?? detectScreenId(for: managedWindow)) != nil
                    Logger.debug(
                        "activeZoneIndices: skipping zone \(zone.index) on \(screenName) [screen \(screenContextStore.loggingIndex(for: screenId))] " +
                        "for window \(windowId) (hasScreen: \(hasScreen))"
                    )
                } else if zone.occupantWindowId != nil {
                    Logger.debug(
                        "activeZoneIndices: no managed window for id \(zone.occupantWindowId!) in zone \(zone.index) on \(screenName) [screen \(screenContextStore.loggingIndex(for: screenId))]"
                    )
                }
                continue
            }

            let pid = managedWindow.backing.pid
            if candidatePids.contains(pid) {
                indices.insert(zone.index)
            } else {
                Logger.debug(
                    "activeZoneIndices: window \(windowId) pid \(pid) not in candidate pid set \(candidatePids) " +
                    "for zone \(zone.index) on \(screenName) [screen \(screenContextStore.loggingIndex(for: screenId))]"
                )
            }
        }
        Logger.debug(
            "activeZoneIndices: resolved indices \(indices.sorted()) for \(screenName) [screen \(screenContextStore.loggingIndex(for: screenId))] with candidate pids \(candidatePids)"
        )
        return indices
    }
}
