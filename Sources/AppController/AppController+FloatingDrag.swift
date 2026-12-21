/// Switches drags between tiled and floating windows and resolves floating drops.
import AppKit

extension AppController: FloatingDragHandlerHost {
    struct TiledToFloatingDragContext {
        var originZoneKey: ZoneKey?
        let originScreenId: CGDirectDisplayID?
        let floatingScreenId: CGDirectDisplayID
        var displacedWindowId: Int?
        let displacedWindowFrame: CGRect?
    }

    // MARK: - Switching drag modes

    func promoteFloatingDragToZone(windowId: Int, frame: CGRect, originScreenId: CGDirectDisplayID?) {
        guard let managed = windowController.window(withId: windowId) else {
            return
        }
        clearFloatingZone(for: windowId, reason: "control-command-drag")
        activeFitSuspendForDrag(windowId: windowId)
        updateAddZoneIndicatorHighlight(pill: nil)
        updateFloatingIndicatorHighlight(screenId: nil)
        let screenId = originScreenId ?? managed.screenDisplayId ?? detectScreenId(for: managed)
        dragDropCoordinator.beginDragSession(
            windowId: windowId,
            frame: frame,
            originZoneKey: nil,
            originScreenId: screenId,
            originatedFromFloating: true
        )
        dragDropCoordinator.updateDragSession(windowId: windowId, frame: frame)
    }

    internal func promoteTiledDragToFloating(
        windowId: Int,
        frame: CGRect,
        originZoneKey: ZoneKey?,
        originScreenId: CGDirectDisplayID?,
        preferredFloatingScreenId: CGDirectDisplayID?
    ) -> Bool {
        guard let managed = windowController.window(withId: windowId),
              !floatingDragHandler.isActive else {
            return false
        }

        let destinationScreenId = preferredFloatingScreenId
            ?? targetedFloatingScreenId
            ?? originZoneKey?.screenId
            ?? originScreenId
            ?? detectScreenId(for: managed)
            ?? activeScreenId()

        let displaced = floatingZoneOccupant(on: destinationScreenId)
        let displacedFrame = displaced.flatMap { captureFloatingScreenFrame(for: $0, on: destinationScreenId) }

        // Clear both sides: zone's record and window's record of the assignment
        if let originKey = originZoneKey,
           let originContext = screenContexts[originKey.screenId] {
            originContext.zoneController.removeWindow(windowId: windowId)
        }
        clearManagedWindowZone(managed)
        // `clearManagedWindowZone` drops ActiveFit suppression. Restore it so
        // switching the drag back to tiling mode cannot trigger a reveal/rest move
        // while we are still dragging the window.
        activeFitSuspendForDrag(windowId: windowId)

        resizeForFloatingDrag(managed, frame: frame, on: destinationScreenId)
        assignWindowToFloatingZone(
            managed,
            on: destinationScreenId,
            // Mid-drag conversion should preserve the live dragged frame; recentering
            // here causes the window to visibly jump under the cursor.
            placement: .currentFrame,
            reason: "control-command-drag-to-floating"
        )
        // Sync so the vacated zone's placeholder appears immediately, without promoting a
        // floating occupant into it (promotion exception). The conversion itself leaves the
        // target untouched — targeting resolves when the drag ends (the move rule runs at the
        // drop, and a cancelled conversion must leave the target as it was).
        let wasDragging = windowController.currentDraggingWindowId == windowId
        syncWindowsToZones(recentlyPlacedInFloatingZone: windowId, explicitlyVacatedZone: originZoneKey)
        // The sync can end the gesture (finding the window minimized, say), leaving no drag to go on.
        // (A conversion at the drop comes after the gesture ended, and goes on to the drop.)
        guard !wasDragging || windowController.currentDraggingWindowId == windowId else {
            return true
        }

        // Store the conversion context BEFORE starting the handler: an updateDrag that finds the
        // drag switched back reverts synchronously, which must find (and consume) this
        // context — storing it afterwards would leave the window stuck floating with a stale
        // context and no active drag.
        tiledToFloatingDragContexts[windowId] = TiledToFloatingDragContext(
            originZoneKey: originZoneKey,
            originScreenId: originScreenId,
            floatingScreenId: destinationScreenId,
            displacedWindowId: displaced?.windowId,
            displacedWindowFrame: displacedFrame
        )

        floatingDragHandler.beginDrag(
            windowId: windowId,
            originScreenId: destinationScreenId,
            convertedFromTiled: true
        )
        floatingDragHandler.updateDrag(frame: frame)

        return true
    }

    /// A tiled window floated mid-drag takes its remembered floating size, or else keeps its own, but
    /// no larger than any floating window is made (see `FloatingZoneCoordinator.maximumSize`). A
    /// window grabbed by any part resizes around the point grabbed. One dragged by its title bar,
    /// which macOS moves itself, keeps its top-left corner.
    private func resizeForFloatingDrag(_ managed: ManagedWindow, frame: CGRect, on screenId: CGDirectDisplayID) {
        guard frame.width > 0, frame.height > 0, let descriptor = descriptor(for: screenId) else {
            return
        }
        let rememberedSize = floatingZoneCoordinator.rememberedSize(for: managed.windowId)
        let floatingSize = rememberedSize ?? frame.size
        let maximum = FloatingZoneCoordinator.maximumSize(on: descriptor)
        let size = CGSize(
            width: windowController.preservesWidth(managed) ? frame.width : min(floatingSize.width, maximum.width),
            height: min(floatingSize.height, maximum.height)
        )
        guard size != frame.size else {
            return
        }
        Logger.debug("Window \(managed.windowId) floated mid-drag resizes from \(frame.size) to \(size)")
        if rememberedSize == nil {
            // Its first floating size, which the floating zone would otherwise read from the window,
            // possibly before a grab's resize lands.
            floatingZoneCoordinator.rememberSize(for: managed.windowId, size: size)
        }
        if let windowGrab, windowGrab.windowId == managed.windowId,
           let pointer = currentCursorAccessibilityPoint() {
            windowGrab.resize(to: size, under: pointer)
        } else {
            WindowController.resizeDraggedWindow(managed.backing.element, to: size)
        }
    }

    func revertFloatingDragToTiled(windowId: Int, frame: CGRect) {
        guard let context = tiledToFloatingDragContexts.removeValue(forKey: windowId),
              let managed = windowController.window(withId: windowId) else {
            return
        }

        // Resume the tiled drag with the origin the reinstatement actually restored; if the
        // origin was taken mid-conversion, the drag continues sourceless (its drop then places
        // or swaps like a tear-out drag instead of clobbering the origin's new occupant).
        let restoredOriginKey = reinstateWindowFromFloatingContext(
            windowId: windowId,
            context: context,
            managed: managed,
            reason: "drag-mode-switched-back"
        )

        dragDropCoordinator.beginDragSession(
            windowId: windowId,
            frame: frame,
            originZoneKey: restoredOriginKey,
            originScreenId: context.originScreenId,
            originatedFromFloating: false
        )
        dragDropCoordinator.updateDragSession(windowId: windowId, frame: frame)
    }

    func resumeFloatingDrag(windowId: Int, frame: CGRect, originScreenId: CGDirectDisplayID?) {
        guard let managed = windowController.window(withId: windowId) else {
            return
        }
        let screenId = originScreenId ?? detectScreenId(for: managed) ?? activeScreenId()
        assignWindowToFloatingZone(
            managed,
            on: screenId,
            placement: .currentFrame,
            reason: "drag-mode-switched-back"
        )
        floatingDragHandler.beginDrag(windowId: windowId, originScreenId: screenId)
        floatingDragHandler.updateDrag(frame: frame)
    }

    private func captureFloatingScreenFrame(for window: ManagedWindow, on screenId: CGDirectDisplayID) -> CGRect? {
        guard let descriptor = descriptor(for: screenId) else {
            return nil
        }
        let actualFrame = window.actualFrame
        // actualFrame is already in accessibility coordinates for external windows
        return descriptor.accessibilityToScreen(actualFrame)
    }

    private func restoreFloatingOccupant(from context: TiledToFloatingDragContext) {
        guard let displacedId = context.displacedWindowId,
              let displaced = windowController.window(withId: displacedId) else {
            return
        }
        // Restore only an occupant that is still ours to restore: if it was independently
        // re-placed meanwhile (e.g. its app unminimized it and it landed in a zone), or the
        // floating slot has since gained a new occupant, leave things as they are.
        guard displaced.zoneIndex == nil,
              !displaced.isInFloatingZone,
              floatingZoneOccupant(on: context.floatingScreenId) == nil else {
            return
        }
        // The revert re-books the occupant itself below; suppress the deminiaturize
        // notification so the unminimize pipeline doesn't re-place (and re-target) it as a
        // newly arrived window. Armed unconditionally: the AX state may already read
        // unminimized while the notification is still in flight, and the suppression is
        // count-limited and time-bounded, so it cannot linger if no event ever arrives.
        suppressNextEvents(for: [displacedId], events: [.deminiaturized], reason: "floating-drag-revert")
        unminimizeWithPrePositioning(displaced, reason: "floating-drag-revert")
        // Restored passively at its pre-drag frame: focus stays with the window being dragged
        // (or just dropped).
        assignWindowToFloatingZone(
            displaced,
            on: context.floatingScreenId,
            placement: context.displacedWindowFrame.map { .frame($0) } ?? .currentFrame,
            activate: false,
            reason: "floating-drag-revert"
        )
    }

    /// Returns the origin zone the window was rebooked into, or nil when the origin was
    /// occupied or gone and the window was left unzoned.
    @discardableResult
    private func reinstateWindowFromFloatingContext(
        windowId: Int,
        context: TiledToFloatingDragContext,
        managed: ManagedWindow,
        reason: String
    ) -> ZoneKey? {
        clearFloatingZone(for: windowId, reason: reason)
        restoreFloatingOccupant(from: context)

        // Only rebook the origin zone if it is still empty — something else may have filled it
        // mid-conversion (e.g. a new window arriving in a still-targeted origin). Overwriting
        // would strand that occupant's assignment; leaving the window unzoned lets the caller
        // route it through the ongoing drag or the normal placement pipeline.
        if let originKey = context.originZoneKey,
           let originContext = screenContexts[originKey.screenId],
           let originZone = originContext.zoneController.zone(at: originKey.index),
           originZone.isEmpty {
            originContext.zoneController.assignWindow(windowId: windowId, toZoneIndex: originKey.index)
            setManagedWindow(managed, screenId: originKey.screenId, zoneIndex: originKey.index)
            // The conversion's sync recorded this zone as empty; without this, its next
            // genuine emptying would not register as newly empty for promotion.
            noteZoneReoccupiedOutsideSync(originKey)
            // No indicator refresh follows while the drag goes on, so the window goes back to the
            // tiled windows' layer here.
            reconcileTilingLayer()
            return originKey
        }
        if let screenId = context.originZoneKey?.screenId ?? context.originScreenId {
            setManagedWindow(managed, screenId: screenId, zoneIndex: nil)
        }
        return nil
    }

    internal func cancelTiledFloatingConversionIfNeeded(windowId: Int, reason: String) {
        guard let context = tiledToFloatingDragContexts.removeValue(forKey: windowId),
              let managed = windowController.window(withId: windowId) else {
            return
        }
        let restoredOriginKey = reinstateWindowFromFloatingContext(
            windowId: windowId,
            context: context,
            managed: managed,
            reason: reason
        )
        if restoredOriginKey == nil {
            // The origin was taken mid-conversion; route the window through normal placement
            // instead of leaving it unzoned.
            windowPlacementManager.placeNewWindow(managed)
        } else {
            syncWindowsToZones()
        }
    }

    // MARK: - Drop targets and overlays

    internal func currentCursorAccessibilityPoint() -> CGPoint? {
        CoordinateConversion.cocoaToAccessibility(
            point: NSEvent.mouseLocation,
            primaryScreenBounds: windowController.primaryScreenBounds
        )
    }

    internal func resolveAddZoneDropTarget(cursorPoint: CGPoint?) -> AddZonePillKey? {
        guard let cursorPoint else { return nil }
        for (pill, frame) in addIndicatorTracker.hitAreas where frame.contains(cursorPoint) {
            return pill
        }
        return nil
    }

    internal func resolveFloatingDropTarget(cursorPoint: CGPoint?) -> CGDirectDisplayID? {
        guard let cursorPoint else { return nil }
        return EdgePillDragPolicy.floatingTarget(
            at: cursorPoint,
            indicatorHitAreas: floatingIndicatorTracker.hitAreas,
            targetedScreenId: targetedFloatingScreenId
        )
    }

    internal func resolveEmptyTilingZoneUnderCursor(cursorPoint: CGPoint?) -> ZoneKey? {
        guard let cursorPoint else { return nil }
        for (screenId, context) in screenContexts {
            if isScreenPausedForFullScreen(screenId) { continue }
            let descriptor = context.descriptor
            for zone in context.zoneController.allZones where zone.isEmpty {
                let accessibilityFrame = descriptor.screenToAccessibility(zone.frame)
                if accessibilityFrame.contains(cursorPoint) {
                    return ZoneKey(screenId: screenId, index: zone.index)
                }
            }
        }
        return nil
    }

    internal func presentFloatingDragOverlays() {
        var descriptors: [ZoneOverlayDescriptor] = []
        for (screenId, context) in screenContexts {
            if isScreenPausedForFullScreen(screenId) { continue }
            let descriptor = context.descriptor
            for zone in context.zoneController.allZones {
                let cocoaFrame = descriptor.screenToCocoa(zone.frame)
                descriptors.append(
                    ZoneOverlayDescriptor(
                        key: .tiled(ZoneKey(screenId: screenId, index: zone.index)),
                        cocoaFrame: cocoaFrame,
                        isEmpty: zone.isEmpty
                    )
                )
            }
        }
        floatingDragOverlayManager.present(over: descriptors)
    }

    internal func tearDownFloatingDragOverlays() {
        floatingDragOverlayManager.tearDown()
    }

    internal func updateFloatingDragOverlayHighlight(zoneKey: ZoneKey?) {
        floatingDragOverlayManager.updateHighlight(to: zoneKey.map { .tiled($0) })
    }

    // MARK: - Drops

    func dropWindowIntoFloatingZone(
        _ managed: ManagedWindow,
        from origin: TargetedZoneManager.TargetedDestination?,
        on screenId: CGDirectDisplayID
    ) {
        // A window dragged out of a tiling zone moves as the move shortcut moves it: it swaps with
        // an occupant (taking over its frame), as when dropped onto an occupied tiling zone.
        if origin?.tiledKey != nil {
            moveWindow(managed.windowId, to: .floating(screenId: screenId), reason: "drag-to-floating-zone")
            return
        }
        // Any other drag (a floating window's, or one without a source zone) replaces the
        // occupant, which minimizes.
        let preMoveTarget = targetedZoneManager.targetedDestination
        clearManagedWindowZone(managed)
        assignWindowToFloatingZone(managed, on: screenId, placement: .dropped, reason: "drag-to-floating-zone")
        targetedZoneManager.retargetAfterMovingWindow(
            from: origin,
            to: .floating(screenId: screenId),
            preMoveTarget: preMoveTarget,
            reason: "drag-to-floating-zone"
        )
        syncWindowsToZones(recentlyPlacedInFloatingZone: managed.windowId, explicitlyVacatedZone: nil)
    }

    func finalizeFloatingDrop(
        windowId: Int,
        finalFrame: CGRect,
        hoveredAddZonePill: AddZonePillKey?,
        hoveredFloatingScreenId: CGDirectDisplayID?,
        finalCursorPoint: CGPoint?
    ) {
        floatingZoneCoordinator.finalizeFloatingDrop(
            windowId: windowId,
            finalFrame,
            hoveredAddZonePill: hoveredAddZonePill,
            hoveredFloatingScreenId: hoveredFloatingScreenId,
            finalCursorPoint: finalCursorPoint,
            dropOrigin: tiledToFloatingDragContexts[windowId]
                .map { .convertedTiledDrag(originZoneKey: $0.originZoneKey) } ?? .floatingWindow
        )
        tiledToFloatingDragContexts.removeValue(forKey: windowId)
    }

    internal func finalizeFloatingDropIntoEmptyZone(windowId: Int, zoneKey: ZoneKey) {
        guard let managed = windowController.window(withId: windowId) else { return }

        // Validate the target zone still exists and is empty before committing.
        guard let context = screenContexts[zoneKey.screenId],
              let zone = context.zoneController.zone(at: zoneKey.index),
              zone.isEmpty else {
            Logger.debug("Auto-promote drop aborted: zone \(zoneKey.index) no longer empty or missing")
            return
        }

        let preMoveTarget = targetedZoneManager.targetedDestination
        let origin = managed.zoneDestination

        clearFloatingZone(for: windowId, reason: "auto-promote-drop-into-empty-zone")

        if let result = windowPlacementManager.assignWindowFromDrag(
            managed,
            to: zoneKey,
            retargetAfterFill: false
        ) {
            displacedWindowCoordinator.resolve(
                result.displacedWindow,
                preferredScreenId: zoneKey.screenId,
                disposition: .reassign
            )
        }
        targetedZoneManager.retargetAfterMovingWindow(
            from: origin,
            to: .tiled(zoneKey),
            preMoveTarget: preMoveTarget,
            reason: "auto-promote-drop-into-empty-zone"
        )

        syncWindowsToZones()
        Logger.debug("Auto-promoted floating drag: window \(windowId) dropped into empty zone \(zoneKey.index) on screen \(screenContextStore.loggingIndex(for: zoneKey.screenId))")
    }
}
