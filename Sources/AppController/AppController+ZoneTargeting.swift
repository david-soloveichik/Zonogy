import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

/// Targeted zone bookkeeping, manual window removal, and the presses mouse gestures take over.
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

    // MARK: - MouseGestureInterceptorDelegate: presses

    func mouseGestureInterceptor(
        _ interceptor: MouseGestureInterceptor,
        claimPressAt location: CGPoint,
        modifiers: CGEventFlags,
        clickCount: Int
    ) -> MouseGesturePress? {
        // Let clicks pass through while the WinShot chooser is active, and while sleep/wake
        // protection lasts (a grab would move its window through AX, which is unreliable then).
        if winShotChooserController.isActive || sleepWakeProtectionActive {
            return nil
        }

        // While CmdTab is visible, any left-click retargets a zone instead of dismissing
        // CmdTab; clicks on our own Zonogy UI pass through to those windows' own handlers;
        // clicks outside every zone fall back to dismissal. See SPECIFICATION-CMDTAB.md.
        if cmdTabController.isActive {
            return handleClickWhileCmdTabVisible(at: location) ? MouseGesturePress(location: location) : nil
        }

        // Not in CmdTab mode: only a gesture-modifier press (Control-Command by default) is
        // Zonogy's. It stays a click, acted on at the release, unless it becomes a drag.
        guard modifiers.contains(ModifierCombinationPreferences.mouseGestures.modifiers.cgEventFlags) else {
            return nil
        }

        // Ctrl+Cmd-click on the Add Zone pill should behave like a regular left-click.
        for (pill, hitArea) in addIndicatorTracker.hitAreas where hitArea.contains(location) {
            return MouseGesturePress(location: location) { [weak self] in
                guard let self else { return }
                self.addZoneIndicatorManager(self.addZoneIndicatorManager, didClickIndicatorFor: pill)
            }
        }

        // Ctrl+Cmd-click on the Floating Zone indicator should behave like a regular left-click.
        for (screenId, hitArea) in floatingIndicatorTracker.hitAreas where hitArea.contains(location) {
            return MouseGesturePress(location: location) { [weak self] in
                guard let self else { return }
                let wasAlreadyTargeted = self.explicitlyTargetedFloatingScreenId == screenId
                self.floatingZoneIndicatorActivated(screenId: screenId, wasAlreadyTargeted: wasAlreadyTargeted, isDoubleClick: clickCount >= 2)
            }
        }

        let topmostNumber = topmostWindowNumber(at: location)
        if shouldPassThroughGestureModifierPress(onWindowNumber: topmostNumber) {
            return nil
        }

        guard let destination = zoneDestination(
            at: location,
            windowUnderClick: managedWindowAtAccessibilityPoint(location)?.0
        ) else {
            return nil
        }

        // A drag grabs the window pressed if Zonogy manages it, even one whose zone is on another
        // display.
        let grabbedWindowId = windowController.allWindows.first { $0.backing.cgWindowId == topmostNumber }?.windowId
        return MouseGesturePress(location: location, grabbedWindowId: grabbedWindowId) { [weak self] in
            guard let self else { return }
            if clickCount >= 2, let grabbedWindowId, let managed = self.windowController.window(withId: grabbedWindowId) {
                self.focusAndCollapseToOneZone(managed)
                return
            }
            // The border flash is driven by the retarget itself (see `retargetForUserGesture`). The
            // second click of a double-click skips the flash so the gesture confirms the target once.
            self.retargetForUserGesture(destination, reason: "control-command-click", flashTarget: clickCount < 2)
        }
    }

    /// A gesture-modifier double-click on a managed window: focuses it, then collapses its display
    /// as Control-Cmd-0 does. The double-click's first click targeted the window's zone, which would
    /// leave the next window to replace this one, so the target settles on that display's floating
    /// zone instead, as when Control-Cmd-0 promotes a floating window.
    private func focusAndCollapseToOneZone(_ managed: ManagedWindow) {
        Logger.debug("Control-Command double-click on window \(managed.windowId): focusing it and collapsing to one zone")
        // Focusing hands the user to the window, as zone navigation's focus commit does: no target
        // change hides the Launcher here, and the final retarget would move it instead.
        launcherController.cancel()
        // Collapsing after the activation keeps the frontmost application from fronting another
        // of its windows when the collapse minimizes its key window.
        raiseWindow(managed) { [weak self] in
            // Only while the window still holds its zone: it may have closed meanwhile.
            guard let self, let destination = managed.zoneDestination, self.occupant(of: destination) === managed else { return }
            self.collapseToOneZone(withActiveWindow: managed, on: destination.screenId)
            self.targetedZoneManager.setFloatingTarget(on: destination.screenId, reason: "control-command-double-click")
        }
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
    /// our own process (see `topmostWindowNumber`), not on our window beneath another application's.
    private func clickLandsOnOwnWindow(at accessibilityLocation: CGPoint) -> Bool {
        NSApp.window(withWindowNumber: topmostWindowNumber(at: accessibilityLocation)) != nil
    }

    /// The number of the topmost window at the location (in accessibility coordinates) that takes
    /// clicks, of any application. Overlays that let clicks through, such as the target border, do
    /// not count.
    private func topmostWindowNumber(at accessibilityLocation: CGPoint) -> Int {
        let cocoaPoint = CoordinateConversion.accessibilityToCocoa(
            point: accessibilityLocation,
            primaryScreenBounds: primaryScreenBounds
        )
        return NSWindow.windowNumber(at: cocoaPoint, belowWindowWithWindowNumber: 0)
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
