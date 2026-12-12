/// Manual and app-driven window resizes, including snapback when focus changes.
import AppKit

extension AppController {
    func windowManualResizeDidEnd(windowId: Int, screenId: CGDirectDisplayID?, frame: CGRect, mouse: MouseButtons.Snapshot) {
        if shouldIgnoreDueToSleepWake(event: "windowManualResizeDidEnd(\(windowId))") {
            return
        }
        if shouldSuppressManualMoveHandling(windowId: windowId, event: "resize") {
            return
        }
        defer {
            // AX focus notifications can lag during edge drags; force this resize event's
            // window into the overlap computation so handles update immediately.
            refreshResizeHandles(frontmostWindowIdOverride: windowId)
        }
        // The resize may have changed the arrangement WinShot records (the floating window's
        // frame, or a tiled window's Sticky Resize size).
        defer { evaluateWinShotAutoSave() }

        guard let managed = windowController.window(withId: windowId) else {
            manualResizeDetachedWindowIds.remove(windowId)
            return
        }

        if isFullScreenTransitionResize(managed: managed, screenId: screenId, frame: frame) {
            Logger.debug("Window \(windowId) resize is a full-screen transition; not treating as a manual resize")
            return
        }

        if managed.isInFloatingZone {
            floatingZoneCoordinator.rememberSize(for: windowId, size: frame.size)
        }

        if collapseToOneZoneIfWindowFillsDisplay(windowId: windowId) {
            return
        }

        guard let zoneIndex = managed.zoneIndex else {
            Logger.debug("Window \(windowId) manual resize ended outside tiled zone; ignoring snapback tracking")
            manualResizeDetachedWindowIds.remove(windowId)
            return
        }

        let resolvedScreenId: CGDirectDisplayID? = {
            if let screenId {
                return screenId
            }
            return managed.screenDisplayId ?? detectScreenId(for: managed)
        }()

        if handleSelfResizeSnapIfNeeded(
            managed: managed,
            screenId: resolvedScreenId,
            zoneIndex: zoneIndex,
            reportedFrame: frame,
            mouse: mouse
        ) {
            return
        }

        manualResizeDetachedWindowIds.insert(windowId)
        rememberManualResizeSize(for: windowId, size: frame.size, reason: "manual-resize-end")

        if let resolvedScreenId {
            let screenIndex = screenContextStore.loggingIndex(for: resolvedScreenId)
            Logger.debug("Window \(windowId) manual resize ended in zone \(zoneIndex) on screen \(screenIndex); deferring snapback until another managed window on this display becomes active or its zones change")
        } else {
            Logger.debug("Window \(windowId) manual resize ended in zone \(zoneIndex) on unknown screen; deferring snapback until another managed window on this display becomes active or its zones change")
        }
    }

    /// True when a non-programmatic resize is actually a native full-screen transition, whose
    /// sizes are macOS's rather than the user's. Treating these as manual resizes would detach the
    /// window and, with Sticky Resize, remember the full-screen size as the user's chosen one.
    ///
    /// The tracker's full-screen window is the transition itself (the entry once the tracker has
    /// latched, and the exit animation, which runs while the window is still tracked). The entry's
    /// first resizes precede the tracker's debounce, so they are recognized by geometry — a frame
    /// spanning the display's width or height (Split View spans only the height) — and confirmed
    /// by the window itself claiming full screen: its `AXFullScreen`, already true then, or the
    /// configured non-native heuristic. The geometry pre-filter keeps those AX reads off the hot
    /// path of ordinary edge-drag resizes; an unreadable frame (`.zero`) is checked directly.
    private func isFullScreenTransitionResize(
        managed: ManagedWindow,
        screenId: CGDirectDisplayID?,
        frame: CGRect
    ) -> Bool {
        if isTrackedFullScreenWindow(managed) {
            return true
        }
        let resolvedScreenId = screenId ?? managed.screenDisplayId ?? detectScreenId(for: managed)
        guard let resolvedScreenId, let descriptor = descriptor(for: resolvedScreenId) else {
            return false
        }
        let displayBounds = descriptor.cocoaBounds
        guard frame == .zero || frame.width >= displayBounds.width || frame.height >= displayBounds.height else {
            return false
        }
        if FullScreenTracker.isWindowFullScreen(element: managed.backing.element) {
            return true
        }
        return shouldTreatAXUnknownWindowAsFullScreen(
            element: managed.backing.element,
            bundleIdentifier: NSRunningApplication(processIdentifier: managed.backing.pid)?.bundleIdentifier,
            screenDisplayId: resolvedScreenId
        )
    }

    private func handleSelfResizeSnapIfNeeded(
        managed: ManagedWindow,
        screenId: CGDirectDisplayID?,
        zoneIndex: Int,
        reportedFrame: CGRect,
        mouse: MouseButtons.Snapshot
    ) -> Bool {
        guard shouldSnapToZoneOnSelfResize(managed: managed) else {
            return false
        }

        guard let screenId,
              let context = screenContexts[screenId],
              let descriptor = descriptor(for: screenId),
              let zone = context.zoneController.zone(at: zoneIndex) else {
            return false
        }

        let isAlreadyDetached = manualResizeDetachedWindowIds.contains(managed.windowId)

        // Judged by the pointer as it was when handling of this resize began: a held left button,
        // or a just-released one with the cursor at the window's border, means a user edge drag,
        // so keep Sticky Resize tracking updated.
        let cursorPoint = descriptor.cocoaToScreen(CGRect(origin: mouse.location, size: .zero)).origin
        let isLikelyUserResize = WindowResizeHeuristics.isLikelyUserEdgeDragResize(
            cursorPoint: cursorPoint,
            windowFrame: reportedFrame,
            edgeProximity: userResizeEdgeProximityThreshold,
            leftMouseButtonDown: mouse.isLeftButtonDown,
            secondsSinceLeftMouseUp: mouse.secondsSinceLeftButtonUp,
            mouseUpGrace: userResizeMouseUpGraceInterval
        )
        let action = WindowSelfResizePolicy.action(
            isAlreadyDetached: isAlreadyDetached,
            isLikelyUserResize: isLikelyUserResize
        )
        switch action {
        case .updateManualResizeTracking:
            let screenIndex = screenContextStore.loggingIndex(for: screenId)
            Logger.debug(
                "Self-resize snap not applied for window \(managed.windowId) in zone \(zone.index) on screen \(screenIndex) (reason: likely-user-edge-drag)"
            )
            return false
        case .ignoreWhileDetached:
            let screenIndex = screenContextStore.loggingIndex(for: screenId)
            Logger.debug(
                "Self-resize snap skipped for window \(managed.windowId) in zone \(zone.index) on screen \(screenIndex) (reason: manually-detached)"
            )
            return true
        case .snapToZone:
            break
        }

        let targetFrame = frameWithMargin(for: zone, in: context.zoneController)
        guard selfResizeSnapDebouncer.shouldAllow(windowId: managed.windowId, targetFrame: targetFrame) else {
            let screenIndex = screenContextStore.loggingIndex(for: screenId)
            Logger.debug(
                "Self-resize snap debounced for window \(managed.windowId) in zone \(zone.index) on screen \(screenIndex)"
            )
            return true
        }

        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug(
            "Self-resize snap: moving window \(managed.windowId) to zone \(zone.index) on screen \(screenIndex) " +
            "(reported frame \(reportedFrame); before the frame read: cursor \(cursorPoint), " +
            "left mouse up \(String(format: "%.2f", mouse.secondsSinceLeftButtonUp)) s earlier)"
        )
        windowController.moveWindow(managed, to: targetFrame, on: descriptor)
        activeFitHandleAssignmentChange(managed: managed, screenId: screenId, zoneIndex: zoneIndex)
        return true
    }

    private func shouldSnapToZoneOnSelfResize(managed: ManagedWindow) -> Bool {
        guard let bundleId = NSRunningApplication(processIdentifier: managed.backing.pid)?.bundleIdentifier else {
            return false
        }
        return windowController.applicationExceptionPolicy.snapsToZoneOnSelfResize(forBundleIdentifier: bundleId)
    }

    // MARK: - Snapback on focus change

    /// Entry point for NSWorkspace app activations (the activated app may be nil).
    internal func handleManualResizeActivationCandidate(pid: pid_t?) {
        // No frontmost application: like ActiveFit, leave detached windows as they are.
        guard let pid else {
            return
        }
        handleManualResizeFocusChange(pid: pid)
    }

    /// Decides what happens to manually-resized (detached) windows when focus moves. This mirrors
    /// ActiveFit's reveal-exit policy so the two features stay consistent: a managed layout window
    /// becoming active returns the other detached windows on its display to their zone frame, while
    /// focus on Zonogy itself or on an unmanaged/untracked window leaves detached windows at their
    /// custom size. Displays are independent, so focus changes on one display never disturb detached
    /// windows on another.
    internal func handleManualResizeFocusChange(pid: pid_t) {
        guard !manualResizeDetachedWindowIds.isEmpty || stickyResizeEnabled else {
            return
        }

        guard pid != getpid(),
              let focused = windowController.focusedWindowIfTracked(pid: pid),
              isLayoutManagedWindow(focused),
              let screenId = focused.screenDisplayId ?? detectScreenId(for: focused) else {
            return
        }

        // A managed layout window became active: snap the other detached windows on its display
        // back to their zone frame, keeping the now-active window at its custom size.
        let candidateIds = manualResizeDetachedWindowIds.filter { windowId in
            windowId != focused.windowId && windowController.window(withId: windowId)?.screenDisplayId == screenId
        }
        Logger.debug("Manual resize focus change for pid \(pid) (focused: \(focused.windowId), candidates on its display: \(candidateIds.count))")
        for windowId in candidateIds {
            snapManuallyResizedWindowBackToZoneIfNeeded(windowId: windowId, reason: "focus-change")
        }

        // Sticky Resize: restore the now-active window's remembered manual size.
        guard stickyResizeEnabled,
              let zoneIndex = focused.zoneIndex else {
            return
        }

        _ = restoreStickyResizeFrameIfNeeded(
            for: focused,
            screenId: screenId,
            zoneIndex: zoneIndex,
            reason: "focus-change"
        )
    }

    internal func snapManuallyResizedWindowBackToZoneIfNeeded(windowId: Int, reason: String) {
        guard manualResizeDetachedWindowIds.contains(windowId) else {
            return
        }

        // ActiveFit owns a window's frame while it is revealed, so — like the Sticky Resize restore
        // and zone sync paths — leave revealed windows alone here instead of snapping them to the
        // zone frame. Moving one would desync its actual position from ActiveFit's cached reveal
        // state (the window would sit at rest while resize-bar avoidance and frame-retry suppression
        // still key off the reveal frame). ActiveFit returns it to rest when focus next moves to
        // another managed window on its display (it deliberately keeps reveal on focus to an
        // unmanaged window).
        if activeFitStates[windowId] != nil {
            return
        }

        defer { manualResizeDetachedWindowIds.remove(windowId) }

        guard let managed = windowController.window(withId: windowId),
              let zoneIndex = managed.zoneIndex else {
            return
        }

        let screenId = managed.screenDisplayId ?? detectScreenId(for: managed)
        guard let screenId,
              let context = screenContexts[screenId],
              let descriptor = descriptor(for: screenId),
              let zone = context.zoneController.zone(at: zoneIndex) else {
            return
        }

        let targetFrame = frameWithMargin(for: zone, in: context.zoneController)
        let screenIndex = screenContextStore.loggingIndex(for: screenId)
        Logger.debug("Manual resize snapback: restoring window \(windowId) to zone \(zone.index) on screen \(screenIndex) (reason: \(reason))")
        windowController.moveWindow(managed, to: targetFrame, on: descriptor)
    }
}
