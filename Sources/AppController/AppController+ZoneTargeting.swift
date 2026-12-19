import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

/// Targeted zone bookkeeping, manual window removal, and zone click interception.
extension AppController {
    func zoneController(for screenId: CGDirectDisplayID) -> ZoneController? {
        screenContexts[screenId]?.zoneController
    }

    internal func removeWindowFromAllZones(
        windowId: Int,
        reason: String = "unspecified",
        retarget: Bool = true,
        logIfUnassigned: Bool = true
    ) {
        // A window leaving the zone system (destroyed, minimized, hidden) terminates any
        // gesture it was part of, including a pending tiled-to-floating conversion: a stale
        // origin must never be restored later, and the eventual mouse-up must not re-place
        // the window. The disappearance is treated plainly — the vacated origin stays empty
        // and a conversion's displaced floating occupant stays minimized, exactly as if the
        // vanished window had displaced it outside a drag. This also runs for placements'
        // pre-detach (placeWindow routes through here); every gesture-specific teardown step
        // is gesture-gated, so placing a window that is not mid-gesture is a no-op.
        terminateManualGestureState(for: windowId)

        // Remembered before the slot is released below, so a floating occupant leaving is not
        // logged as a window that held no zone.
        let wasFloatingOccupant = floatingZoneCoordinator.isWindowInFloatingZone(windowId)

        // Clear the window's record of its zone assignment (ManagedWindow -> Zone)
        if let managed = windowController.window(withId: windowId) {
            clearManagedWindowZone(managed)
        }

        var removed = false
        var emptyZoneKey: ZoneKey?

        // Clear each zone's record of this window (Zone -> ManagedWindow)
        for (screenId, context) in screenContexts {
            if let zone = context.zoneController.zoneForWindow(windowId: windowId) {
                Logger.debug(
                    "Removing window \(windowId) from zone \(zone.index) on \(context.descriptor.localizedName) [\(screenId)] (reason: \(reason))"
                )
                context.zoneController.removeWindow(windowId: windowId)
                removed = true
                // Specification: Whenever a tiling zone becomes empty, target that zone.
                emptyZoneKey = ZoneKey(screenId: screenId, index: zone.index)
            } else {
                context.zoneController.removeWindow(windowId: windowId)
            }
        }

        if retarget, let emptyZoneKey = emptyZoneKey {
            targetedZoneManager.setTargetedZone(emptyZoneKey, reason: reason)
            // Auto-show Launcher if the emptied zone is now the targeted zone.
            // This handles the case where the zone was already targeted (setTargetedZone returns early).
            autoShowLauncherIfEmptyTargetedTiledZone()
        }

        clearFloatingZone(for: windowId, reason: reason)

        if !removed, !wasFloatingOccupant, logIfUnassigned {
            Logger.debug("Requested removal of window \(windowId) from all zones but none were assigned (reason: \(reason))")
        }
    }
    /// The floating zone whose bar is colored: an explicitly targeted one. An implicit floating
    /// target draws no indicator (see `TargetedZoneManager.isFloatingTargetExplicit`).
    internal var explicitlyTargetedFloatingScreenId: CGDirectDisplayID? {
        targetedZoneManager.isFloatingTargetExplicit ? targetedFloatingScreenId : nil
    }

    /// The implicitly targeted floating zone, drawn only by the debug highlight.
    internal var implicitlyTargetedFloatingScreenId: CGDirectDisplayID? {
        targetedZoneManager.isFloatingTargetExplicit ? nil : targetedFloatingScreenId
    }

    /// Targets a floating zone dropped onto (a pointing gesture): explicit until the arriving
    /// window fills it, and confirmed with the bar's flash even when the zone was already targeted,
    /// which fires no change event of its own. The occupant stays until that window replaces it,
    /// taking over its frame (see `holdFloatingOccupantForDrop`).
    internal func targetFloatingZoneForDrop(on screenId: CGDirectDisplayID, reason: String) {
        let wasAlreadyTargeted = targetedZoneManager.targetedDestination == .floating(screenId: screenId)
        targetedZoneManager.setFloatingTarget(on: screenId, reason: reason, explicit: true)
        holdFloatingOccupantForDrop(on: screenId)
        if wasAlreadyTargeted {
            pulseFloatingTargetFeedback(for: screenId)
        }
    }

    /// Holds the occlusion minimization of `screenId`'s floating occupant, so the window a drop into
    /// that floating zone opens still finds it to replace, taking over its frame. The hold lasts the
    /// settle delay, which covers an application building a window.
    internal func holdFloatingOccupantForDrop(on screenId: CGDirectDisplayID) {
        floatingZoneCoordinator.holdOcclusionMinimizationForDrop(
            on: screenId,
            duration: SecondsPreference.settleDelay.loadDuration()
        )
    }

    internal func zoneKey(for screenId: CGDirectDisplayID, index: Int) -> ZoneKey {
        ZoneKey(screenId: screenId, index: index)
    }

    /// The zone a click at `location` (accessibility coordinates) points at: the tiling zone
    /// containing it, or that display's floating zone when the click lands on its window, the topmost
    /// managed window there (`windowUnderClick`).
    private func zoneDestination(
        at location: CGPoint,
        windowUnderClick: ManagedWindow?
    ) -> TargetedZoneManager.TargetedDestination? {
        guard let key = zoneKey(containingScreenPoint: location) else {
            return nil
        }
        if let windowUnderClick,
           floatingZoneOccupant(on: key.screenId)?.windowId == windowUnderClick.windowId {
            return .floating(screenId: key.screenId)
        }
        return .tiled(key)
    }

    private func zoneKey(containingScreenPoint location: CGPoint) -> ZoneKey? {
        let locationRect = CGRect(origin: location, size: .zero)

        for screenId in screenOrder {
            guard let context = screenContexts[screenId] else {
                continue
            }
            if isScreenPausedForFullScreen(screenId) {
                continue
            }

            let descriptor = context.descriptor
            let accessibilityBounds = descriptor.screenToAccessibility(descriptor.visibleScreenBounds)
            guard accessibilityBounds.contains(location) else {
                continue
            }

            let screenPoint = descriptor.accessibilityToScreen(locationRect).origin
            if let zone = context.zoneController.allZones.first(where: { $0.frame.contains(screenPoint) }) {
                return ZoneKey(screenId: screenId, index: zone.index)
            }

            return nil
        }

        return nil
    }

    internal func setManagedWindow(_ managed: ManagedWindow, screenId: CGDirectDisplayID, zoneIndex: Int?) {
        managed.screenDisplayId = screenId
        managed.zoneIndex = zoneIndex
        // Zonogy has decided where the window goes, so no unminimize placement is left pending.
        managed.awaitsUnminimizePlacement = false
        if zoneIndex != nil {
            clearFloatingZone(for: managed.windowId, reason: "assigned-to-tiled-zone")
        }
        activeFitHandleAssignmentChange(managed: managed, screenId: screenId, zoneIndex: zoneIndex)
    }

    internal func clearManagedWindowZone(_ managed: ManagedWindow) {
        clearRememberedManualResizeSize(for: managed.windowId, reason: "assignment-cleared")
        managed.zoneIndex = nil
        managed.screenDisplayId = nil
        managed.isInFloatingZone = false
        clearRevealModeForWindow(windowId: managed.windowId, transitionToRest: false, reason: "assignment-cleared")
        activeFitClearSuppressionForWindow(managed.windowId)
    }

    internal func detectScreenId(for managed: ManagedWindow) -> CGDirectDisplayID? {
        if let existing = managed.screenDisplayId, screenContexts[existing] != nil {
            return existing
        }

        guard let cocoaFrame = cocoaFrame(for: managed) else {
            return nil
        }

        if let screenId = screenIdForCocoaFrame(cocoaFrame) {
            return screenId
        }

        // Fallback: check if the frame origin is contained in any screen
        for (screenId, context) in screenContexts {
            if context.descriptor.cocoaBounds.contains(cocoaFrame.origin) {
                return screenId
            }
        }

        return nil
    }

    internal func detectScreenId(for element: AXUIElement) -> CGDirectDisplayID? {
        guard let position = ManagedWindow.copyCGPointValue(element: element, attribute: kAXPositionAttribute as CFString),
              let size = ManagedWindow.copyCGSizeValue(element: element, attribute: kAXSizeAttribute as CFString) else {
            return nil
        }

        let accessibilityFrame = CGRect(origin: position, size: size)
        let cocoaFrame = CoordinateConversion.accessibilityToCocoa(
            accessibilityFrame: accessibilityFrame,
            primaryScreenBounds: primaryScreenBounds
        )

        if let screenId = screenIdForCocoaFrame(cocoaFrame) {
            return screenId
        }

        for (screenId, context) in screenContexts {
            if context.descriptor.cocoaBounds.contains(cocoaFrame.origin) {
                return screenId
            }
        }

        return nil
    }

    /// Returns the screen ID that has the largest intersection with the given Cocoa frame.
    /// Returns nil if the frame doesn't intersect any screen.
    internal func screenIdForCocoaFrame(_ cocoaFrame: CGRect) -> CGDirectDisplayID? {
        var bestId: CGDirectDisplayID?
        var largestArea: CGFloat = 0

        for (screenId, context) in screenContexts {
            let intersection = cocoaFrame.intersection(context.descriptor.cocoaBounds)
            if intersection.isNull {
                continue
            }
            let area = intersection.width * intersection.height
            if area > largestArea {
                largestArea = area
                bestId = screenId
            }
        }

        return largestArea > 0 ? bestId : nil
    }

    internal func cocoaFrame(for managed: ManagedWindow) -> CGRect? {
        let element = managed.backing.element
        guard let position = ManagedWindow.copyCGPointValue(element: element, attribute: kAXPositionAttribute as CFString),
              let size = ManagedWindow.copyCGSizeValue(element: element, attribute: kAXSizeAttribute as CFString) else {
            return nil
        }
        let accessibilityFrame = CGRect(origin: position, size: size)
        return CoordinateConversion.accessibilityToCocoa(
            accessibilityFrame: accessibilityFrame,
            primaryScreenBounds: primaryScreenBounds
        )
    }

    // MARK: - Zone indicator clicks

    func zoneIndicatorActivated(_ key: ZoneKey, wasAlreadyTargeted: Bool, isDoubleClick: Bool) {
        if isScreenPausedForFullScreen(key.screenId) {
            Logger.debug("Zone indicator activated on full-screen screen \(screenContextStore.loggingIndex(for: key.screenId)); ignoring")
            return
        }
        let screenIndex = screenContextStore.loggingIndex(for: key.screenId)
        Logger.debug("Zone indicator activated for zone \(key.index) on screen \(screenIndex) (wasAlreadyTargeted: \(wasAlreadyTargeted), isDoubleClick: \(isDoubleClick))")
        let trigger: String? = ((isDoubleClick || wasAlreadyTargeted) && !cmdTabController.isActive) ? "indicator-clicked" : nil
        retargetForUserGesture(.tiled(key), reason: "indicator-clicked", openingLauncherWith: trigger, flashTarget: !isDoubleClick)
    }

    func floatingZoneIndicatorActivated(screenId: CGDirectDisplayID, wasAlreadyTargeted: Bool, isDoubleClick: Bool) {
        if isScreenPausedForFullScreen(screenId) {
            Logger.debug("Floating indicator activated on full-screen screen \(screenContextStore.loggingIndex(for: screenId)); ignoring")
            return
        }
        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug("Floating zone indicator activated on screen \(screenIndex) (wasAlreadyTargeted: \(wasAlreadyTargeted), isDoubleClick: \(isDoubleClick))")
        let trigger: String? = ((isDoubleClick || wasAlreadyTargeted) && !cmdTabController.isActive) ? "floating-indicator-clicked" : nil
        retargetForUserGesture(.floating(screenId: screenId), reason: "floating-indicator-clicked", openingLauncherWith: trigger, flashTarget: !isDoubleClick)
    }

    func addZoneIndicatorManager(_ manager: AddZoneIndicatorManager, didClickIndicatorFor pill: AddZonePillKey) {
        if isScreenPausedForFullScreen(pill.screenId) {
            Logger.debug("Add zone indicator clicked on full-screen screen \(screenContextStore.loggingIndex(for: pill.screenId)); ignoring")
            return
        }
        let screenIndex = screenContextStore.loggingIndex(for: pill.screenId)
        Logger.debug("Add zone indicator clicked on screen \(screenIndex) (\(pill.side.rawValue) side)")
        addZone(on: pill.screenId, side: pill.side)
    }

    // MARK: - ZoneClickInterceptorDelegate

    func zoneClickInterceptor(
        _ interceptor: ZoneClickInterceptor,
        shouldConsumeClickAt location: CGPoint,
        modifiers: CGEventFlags,
        clickCount: Int
    ) -> Bool {
        // Don't intercept clicks when WinShot chooser is active - allow clicks to pass through
        if winShotChooserController.isActive {
            return false
        }

        // While CmdTab is visible, any left-click retargets a zone instead of dismissing
        // CmdTab; clicks on our own Zonogy UI pass through to those windows' own handlers;
        // clicks outside every zone fall back to dismissal. See SPECIFICATION-CMDTAB.md.
        if cmdTabController.isActive {
            return handleClickWhileCmdTabVisible(at: location)
        }

        // Not in CmdTab mode: only a gesture-modifier click (Control-Command by default) targets.
        guard modifiers.contains(ModifierCombinationPreferences.mouseGestures.modifiers.cgEventFlags) else {
            return false
        }

        // Ctrl+Cmd-click on the Add Zone pill should behave like a regular left-click.
        for (pill, hitArea) in addIndicatorTracker.hitAreas {
            if hitArea.contains(location) {
                addZoneIndicatorManager(addZoneIndicatorManager, didClickIndicatorFor: pill)
                return true
            }
        }

        // Ctrl+Cmd-click on the Floating Zone indicator should behave like a regular left-click.
        for (screenId, hitArea) in floatingIndicatorTracker.hitAreas {
            if hitArea.contains(location) {
                let wasAlreadyTargeted = explicitlyTargetedFloatingScreenId == screenId
                floatingZoneIndicatorActivated(screenId: screenId, wasAlreadyTargeted: wasAlreadyTargeted, isDoubleClick: clickCount >= 2)
                return true
            }
        }

        let windowUnderClick = managedWindowAtAccessibilityPoint(location)?.0
        if let windowUnderClick, shouldPassThroughGestureModifierClick(on: windowUnderClick) {
            return false
        }

        guard let destination = zoneDestination(at: location, windowUnderClick: windowUnderClick) else {
            return false
        }

        let trigger: String? = clickCount >= 2 ? "control-command-double-click" : nil
        // The border flash is driven by the retarget itself (see `retargetForUserGesture`). The
        // second click of a double-click skips the flash so the gesture confirms the target once.
        retargetForUserGesture(destination, reason: "control-command-click", openingLauncherWith: trigger, flashTarget: clickCount < 2)
        return true
    }

    /// Route a left-click while CmdTab is visible. Returns true if the event should be consumed.
    private func handleClickWhileCmdTabVisible(at location: CGPoint) -> Bool {
        // If the click lands on one of our own windows, let AppKit route it to that window and do
        // nothing here: interactive zone UI (CmdTab rows, placeholder surface and its ×/⌄ button,
        // indicators, resize bars) dispatches its own mouseDown, and retargeting or dismissing from
        // here would fight that dispatch.
        if clickLandsOnOwnWindow(at: location) {
            return false
        }

        if let destination = zoneDestination(
            at: location,
            windowUnderClick: managedWindowAtAccessibilityPoint(location)?.0
        ) {
            // Retarget as a gesture-modifier click does (committing CmdTab's tentative retarget
            // session), but never open the Launcher over CmdTab.
            retargetForUserGesture(destination, reason: "cmdtab-click-retarget")
            return true
        }

        // Click didn't land on any Zonogy UI or any tiling zone (desktop, menu bar, dock,
        // full-screen space, or a managed window outside every zone): dismiss CmdTab. Other
        // dismiss paths (Escape, modifier release, full-screen pause) are unchanged.
        cmdTabController.cancel()
        return false
    }

    /// Returns true if a click at the location (in accessibility coordinates) lands on a window of
    /// our own process: the topmost window there that takes clicks. Overlays that let clicks through,
    /// such as the target border, do not count, nor does our window beneath another application's.
    private func clickLandsOnOwnWindow(at accessibilityLocation: CGPoint) -> Bool {
        let cocoaPoint = CoordinateConversion.accessibilityToCocoa(
            point: accessibilityLocation,
            primaryScreenBounds: primaryScreenBounds
        )
        let windowNumber = NSWindow.windowNumber(at: cocoaPoint, belowWindowWithWindowNumber: 0)
        return NSApp.window(withWindowNumber: windowNumber) != nil
    }

    /// Flash the targeted zone's border as purely visual confirmation. Deferred to the next runloop
    /// tick so the work it does — creating the occupied-zone overlay panel, or kicking off the
    /// placeholder border animation — never delays the target-change logic that triggered it.
    ///
    /// Because it's deferred, targeting may have moved on by the time it fires (e.g. a chained
    /// operation that retargets several times in one turn, like placeholder activation that then
    /// promotes a floating window into the zone). We re-read live state at fire time: skip unless
    /// `key` is still the target — so we confirm the final target instead of leaving a stale pulse on
    /// a zone we already left — then no-op if its zone/placeholder has since vanished.
    func flashTargetFeedback(for key: ZoneKey) {
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.targetedZoneManager.targetedDestination == .tiled(key) else { return }
            if self.placeholderCoordinator.hasPlaceholder(for: key) {
                self.placeholderCoordinator.flashPlaceholderBorder(for: key)
            } else if let cocoaFrame = self.targetedOccupiedZoneBorderFrame() {
                // Only an *occupied* targeted zone gets the border flash. A placeholder-less empty zone
                // (e.g. UnderCovers) returns nil here, so we don't strand a persistent border over it.
                self.occupiedZoneTargetOverlay.flash(at: cocoaFrame)
            }
        }
    }

    /// Pop the floating-zone indicator when its zone becomes the target, and flash the border around
    /// its window when it has one — the floating-zone analog of `flashTargetFeedback`. Deferred to the
    /// next runloop tick for the same reasons: it runs after the synchronous indicator refresh that
    /// resets the pill to its resting frame, and re-reads live state so we only pop when this
    /// floating zone is still the final target.
    func pulseFloatingTargetFeedback(for screenId: CGDirectDisplayID) {
        DispatchQueue.main.async { [weak self] in
            // Only an explicit floating target is drawn, so only it can be confirmed.
            guard let self, self.explicitlyTargetedFloatingScreenId == screenId else { return }
            self.floatingIndicatorManager.pulseTargeted(screenId: screenId)
            if let cocoaFrame = self.targetedOccupiedZoneBorderFrame() {
                self.occupiedZoneTargetOverlay.flash(at: cocoaFrame)
            }
        }
    }

    /// Confirm the currently targeted zone with its target-change animation — a tiling-zone border
    /// flash or a floating-zone indicator pulse. Used by `targetedZoneDidChange` on a real change, and
    /// by operations like zone removal that must confirm the resulting target even when its identity
    /// is unchanged (and so fired no change event). Callers apply the usual startup/suppression gate.
    func flashCurrentTargetFeedback() {
        switch targetedZoneManager.targetedDestination {
        case .tiled(let key):
            flashTargetFeedback(for: key)
        case .floating(let screenId):
            pulseFloatingTargetFeedback(for: screenId)
        case nil:
            break
        }
    }

    /// Runs `body` with the target-change border flash suppressed, restoring the prior state after.
    /// Used for operations whose retarget should not flash — e.g. creating a zone targets the new
    /// zone, but the appearing placeholder already draws the eye, so an extra flash looks wrong.
    func withTargetChangeFlashSuppressed(_ body: () -> Void) {
        let previous = suppressTargetChangeFlash
        suppressTargetChangeFlash = true
        defer { suppressTargetChangeFlash = previous }
        body()
    }

}
