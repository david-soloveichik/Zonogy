import Foundation
import AppKit
import ApplicationServices

/// Zone indicator refresh: visual UI for zone targeting, add-zone, floating zone, and resize handles.
extension AppController {

    private func zoneIndicatorDescriptors(forScreens screenIds: Set<CGDirectDisplayID>? = nil) -> [ZoneIndicatorDescriptor] {
        var descriptors: [ZoneIndicatorDescriptor] = []

        for (screenId, context) in screenContexts {
            if let screenIds, !screenIds.contains(screenId) {
                continue
            }
            guard !isScreenPausedForFullScreen(screenId) else {
                continue
            }
            let screenDescriptor = context.descriptor
            for zone in context.zoneController.allZones {
                let key = ZoneKey(screenId: screenId, index: zone.index)
                // Only show the indicator for the targeted zone.
                guard key == targetedZoneKey else { continue }
                let frame = indicatorFrame(for: zone, controller: context.zoneController, descriptor: screenDescriptor)
                guard frame.width > 0, frame.height > 0 else {
                    continue
                }
                descriptors.append(
                    ZoneIndicatorDescriptor(
                        key: key,
                        cocoaFrame: frame,
                        isTargeted: true
                    )
                )
            }
        }

        return descriptors
    }

    internal func refreshZoneIndicators(forScreens screenIds: Set<CGDirectDisplayID>? = nil) {
        let descriptors = zoneIndicatorDescriptors(forScreens: screenIds)

        if let screenIds {
            indicatorManager.present(over: descriptors, forScreens: screenIds)
        } else if descriptors.isEmpty {
            indicatorManager.tearDown()
        } else {
            indicatorManager.present(over: descriptors)
        }
    }

    private func indicatorFrame(for zone: Zone, controller: ZoneController, descriptor: ScreenDescriptor) -> CGRect {
        let screenBounds = descriptor.visibleScreenBounds.standardized
        let contentFrame = frameWithMargin(for: zone, in: controller).standardized
        let indicatorHeight: CGFloat = 6
        let minWidth: CGFloat = 40
        let targetWidth = max(minWidth, (contentFrame.width / 3).rounded())
        let clampedWidth = min(targetWidth, contentFrame.width)

        var originX = (contentFrame.midX - clampedWidth / 2).rounded()
        originX = max(screenBounds.minX, min(originX, screenBounds.maxX - clampedWidth))

        let offset: CGFloat = 2
        let fallbackBottom = contentFrame.minY - offset
        var originY = fallbackBottom - indicatorHeight
        var usedGapPlacement = false

        // Center the indicator in the margin between this zone and the zone directly above it
        // (the zone whose bottom edge meets this zone's top edge).
        let zoneFrame = zone.frame.standardized
        let zoneAbove = controller.allZones.first { other in
            guard other !== zone else { return false }
            let otherFrame = other.frame.standardized
            let horizontalOverlap = min(zoneFrame.maxX, otherFrame.maxX) - max(zoneFrame.minX, otherFrame.minX)
            return abs(otherFrame.maxY - zoneFrame.minY) <= edgeAlignmentTolerance && horizontalOverlap > 0
        }

        if let zoneAbove {
            let aboveContentFrame = frameWithMargin(for: zoneAbove, in: controller).standardized
            let gapTop = aboveContentFrame.maxY
            let gapBottom = contentFrame.minY

            if gapBottom > gapTop {
                let midpoint = ((gapTop + gapBottom) / 2).rounded()
                originY = (midpoint - indicatorHeight / 2).rounded()
                usedGapPlacement = true
            }
        }

        if originY < screenBounds.minY {
            originY = screenBounds.minY
        }
        if originY + indicatorHeight > screenBounds.maxY {
            originY = screenBounds.maxY - indicatorHeight
        }

        if !usedGapPlacement {
            let maxIndicatorBottom = fallbackBottom
            if originY + indicatorHeight > maxIndicatorBottom {
                originY = max(screenBounds.minY, maxIndicatorBottom - indicatorHeight)
            }
        }

        let indicatorFrame = CGRect(x: originX, y: originY, width: clampedWidth, height: indicatorHeight)
        return descriptor.screenToCocoa(indicatorFrame).standardized
    }

    internal func refreshIndicators() {
        // Every change of zone occupancy ends here, so the tiling layer follows it too.
        reconcileTilingLayer()
        refreshZoneIndicators()
        placeholderCoordinator.setTargetedZone(targetedZoneKey)
        // The Launcher anchors to the targeted zone while open, so that zone's placeholder
        // (if any) keeps its search pill highlighted.
        placeholderCoordinator.setLauncherZone(launcherController.isActive ? targetedZoneKey : nil)
        refreshOccupiedZoneTargetBorder()

        // Refresh add-zone indicators: one bar per layout-style edge with remaining capacity.
        var addZoneDescriptors: [AddZoneIndicatorDescriptor] = []
        var newAddZoneHitAreas: [AddZonePillKey: CGRect] = [:]

        for (screenId, context) in screenContexts {
            guard !isScreenPausedForFullScreen(screenId) else {
                continue
            }
            let controller = context.zoneController
            let screenDescriptor = context.descriptor

            for side in controller.layoutStyle.barSides {
                guard controller.canAddZone(on: side) else { continue }
                guard let frames = addZoneIndicatorFrames(for: screenDescriptor, side: side) else {
                    continue
                }
                let pill = AddZonePillKey(screenId: screenId, side: side)
                addZoneDescriptors.append(AddZoneIndicatorDescriptor(pill: pill, frame: frames.cocoa))
                newAddZoneHitAreas[pill] = frames.accessibility
            }
        }

        addIndicatorTracker.updateHitAreas(newAddZoneHitAreas)

        if addZoneDescriptors.isEmpty {
            addZoneIndicatorManager.tearDown()
        } else {
            addZoneIndicatorManager.present(for: addZoneDescriptors)
        }

        var floatingDescriptors: [FloatingZoneIndicatorDescriptor] = []
        var newFloatingHitAreas: [CGDirectDisplayID: CGRect] = [:]
        for (screenId, context) in screenContexts {
            guard !isScreenPausedForFullScreen(screenId) else {
                continue
            }
            guard let frames = floatingIndicatorFrames(for: context.descriptor) else {
                continue
            }
            let descriptor = FloatingZoneIndicatorDescriptor(
                screenId: screenId,
                cocoaFrame: frames.cocoa,
                isTargeted: explicitlyTargetedFloatingScreenId == screenId,
                isDebugImplicitTarget: isHighlightImplicitFloatingTargetInSettings
                    && implicitlyTargetedFloatingScreenId == screenId,
                isOccupied: floatingZoneOccupant(on: screenId) != nil,
                isDragHighlighted: floatingIndicatorTracker.highlighted == screenId
            )
            floatingDescriptors.append(descriptor)
            newFloatingHitAreas[screenId] = frames.accessibility
        }

        floatingIndicatorTracker.updateHitAreas(newFloatingHitAreas)

        if floatingDescriptors.isEmpty {
            floatingIndicatorManager.tearDown()
        } else {
            floatingIndicatorManager.present(over: floatingDescriptors)
        }
    }

    /// Cocoa frame of the targeted zone *when it is occupied* and on a live (non-paused) screen — the
    /// region the persistent occupied-zone border (and its target-change pulse) should cover: a
    /// tiling zone's frame, or the window in an explicitly targeted floating zone (the frame Zonogy
    /// last observed). Returns nil when the target is empty, implicit, suppressed, paused, or absent;
    /// those cases are highlighted by the placeholder or the floating zone's bar (or not at all),
    /// never by this overlay. Also nil while the user drags or resizes the floating window (see
    /// `windowCachedFrameDidChange`). Single source of truth so the border's resting visibility and
    /// its flash never disagree about what counts as "occupied" (e.g. an UnderCovers empty zone has
    /// no placeholder yet must not get an occupied border).
    internal func targetedOccupiedZoneBorderFrame() -> CGRect? {
        switch targetedZoneManager.targetedDestination {
        case .tiled(let key)?:
            guard !isScreenPausedForFullScreen(key.screenId),
                  let context = screenContexts[key.screenId],
                  let zone = context.zoneController.zone(at: key.index),
                  zone.occupantWindowId != nil else {
                return nil
            }
            return context.descriptor.screenToCocoa(frameWithMargin(for: zone, in: context.zoneController))
        case .floating(let screenId)?:
            guard !isScreenPausedForFullScreen(screenId),
                  !windowController.isWaitingForLeftMouseUp(.targetBorder),
                  let frame = outlinedFloatingWindow?.cachedFrame else {
                return nil
            }
            return CoordinateConversion.accessibilityToCocoa(accessibilityFrame: frame, primaryScreenBounds: primaryScreenBounds)
        case nil:
            return nil
        }
    }

    /// The window in the explicitly targeted floating zone, which the target border outlines.
    private var outlinedFloatingWindow: ManagedWindow? {
        explicitlyTargetedFloatingScreenId.flatMap(floatingZoneOccupant(on:))
    }

    /// Show the persistent target border over the targeted zone when it is occupied (the
    /// occupied-zone analog of the highlighted placeholder border drawn for a targeted empty zone),
    /// otherwise hide it. Empty targeted zones are highlighted by their placeholder instead.
    internal func refreshOccupiedZoneTargetBorder() {
        if let cocoaFrame = targetedOccupiedZoneBorderFrame() {
            occupiedZoneTargetOverlay.show(at: cocoaFrame)
        } else {
            occupiedZoneTargetOverlay.hide()
        }
    }

    /// Keeps the target border on the floating window it outlines as the window moves or resizes,
    /// except while the left button is held: the user dragging or resizing the window, whose
    /// application reports the new frames too seldom (about ten a second) for the border to follow
    /// smoothly. Then the border hides until the release.
    func windowCachedFrameDidChange(windowId: Int) {
        guard outlinedFloatingWindow?.windowId == windowId else {
            return
        }
        windowController.performAtLeftMouseUpIfHeld(.targetBorder) { [weak self] in
            guard let self else { return }
            // The release can come before the window reports its final frame, so read it.
            if let window = self.outlinedFloatingWindow {
                self.windowController.recordCachedFrame(for: window)
            }
            self.refreshOccupiedZoneTargetBorder()
        }
        refreshOccupiedZoneTargetBorder()
    }

    /// The hit overhang to apply past a pill's screen edge: the full constant when the strip just
    /// beyond the edge is void (no display owns it — exactly where the OS pins a slammed cursor),
    /// and zero where another display adjoins (the cursor travels through instead of pinning, and
    /// an overhang there would reach into the neighbor's territory).
    private func edgeHitOverhang(pastCocoaStrip strip: CGRect, of descriptor: ScreenDescriptor) -> CGFloat {
        for (screenId, context) in screenContexts where screenId != descriptor.displayId {
            if context.descriptor.cocoaBounds.intersects(strip) {
                return 0
            }
        }
        return EdgeIndicatorPillSizing.edgeHitOverhang
    }

    private func addZoneIndicatorFrames(
        for descriptor: ScreenDescriptor,
        side: ZoneSide
    ) -> (cocoa: CGRect, accessibility: CGRect)? {
        let bounds = descriptor.cocoaBounds.standardized
        guard bounds.width > 0, bounds.height > 0 else {
            return nil
        }

        // Height: 1/3 of screen height
        let indicatorHeight = (bounds.height / 3).rounded()
        let originY = (bounds.midY - indicatorHeight / 2).rounded()

        // Width: the visible pill thickness plus the offscreen hit overhang past the screen edge.
        let outerStrip = side == .right
            ? CGRect(x: bounds.maxX, y: originY, width: EdgeIndicatorPillSizing.edgeHitOverhang, height: indicatorHeight)
            : CGRect(x: bounds.minX - EdgeIndicatorPillSizing.edgeHitOverhang, y: originY, width: EdgeIndicatorPillSizing.edgeHitOverhang, height: indicatorHeight)
        let overhang = edgeHitOverhang(pastCocoaStrip: outerStrip, of: descriptor)
        let indicatorWidth = EdgeIndicatorPillSizing.baseThickness + overhang

        // Position on the bar's screen edge, vertically centered, with the overhang outside the edge
        let originX = side == .right
            ? bounds.maxX - EdgeIndicatorPillSizing.baseThickness
            : bounds.minX - overhang

        let cocoaFrame = CGRect(x: originX, y: originY, width: indicatorWidth, height: indicatorHeight).standardized
        let screenFrame = descriptor.cocoaToScreen(cocoaFrame).standardized
        let accessibilityFrame = descriptor.screenToAccessibility(screenFrame).standardized
        return (cocoa: cocoaFrame, accessibility: accessibilityFrame)
    }

    /// Canonical Cocoa and global (accessibility-coordinate) frames of a screen's floating-zone bar.
    internal func floatingIndicatorFrames(for descriptor: ScreenDescriptor) -> (cocoa: CGRect, accessibility: CGRect)? {
        let bounds = descriptor.visibleScreenBounds.standardized
        let cocoaBounds = descriptor.cocoaBounds.standardized
        let fullBounds = descriptor.cocoaToScreen(descriptor.cocoaBounds).standardized
        guard bounds.width > 0, bounds.height > 0 else {
            return nil
        }

        let width = min(max((bounds.width / 3).rounded(), 80), bounds.width)
        var originX = (bounds.midX - width / 2).rounded()
        originX = max(bounds.minX, min(originX, bounds.maxX - width))
        // originX is screen-local; the void-strip test runs in global Cocoa coordinates.
        let outerStrip = CGRect(
            x: cocoaBounds.minX + originX,
            y: cocoaBounds.minY - EdgeIndicatorPillSizing.edgeHitOverhang,
            width: width,
            height: EdgeIndicatorPillSizing.edgeHitOverhang
        )
        let overhang = edgeHitOverhang(pastCocoaStrip: outerStrip, of: descriptor)
        let height = EdgeIndicatorPillSizing.baseThickness + overhang
        // Visibly flush with the true screen bottom — beneath a bottom Dock's icons, in the margin
        // between them and the screen edge, just as the add-zone bars share a side Dock's edge.
        // The hit overhang extends past the edge so a cursor pinned on the boundary still hits.
        let originY = fullBounds.maxY - EdgeIndicatorPillSizing.baseThickness
        let screenFrame = CGRect(x: originX, y: originY, width: width, height: height).standardized
        let cocoaFrame = descriptor.screenToCocoa(screenFrame).standardized
        let accessibilityFrame = descriptor.screenToAccessibility(screenFrame).standardized
        return (cocoa: cocoaFrame, accessibility: accessibilityFrame)
    }

    func addZoneIndicatorHitAreas() -> [AddZonePillKey: CGRect] {
        addIndicatorTracker.hitAreas
    }

    func updateAddZoneIndicatorHighlight(pill: AddZonePillKey?) {
        // The tracker can drop the highlight on its own when hit areas change mid-drag
        // (e.g. a drop onto the bar fills the screen to max zones and removes it), so the
        // manager must see every update, not just tracker-visible changes; it self-guards.
        addIndicatorTracker.highlighted = pill
        addZoneIndicatorManager.updateDragHighlight(pill: pill)
    }

    func floatingIndicatorHitAreas() -> [CGDirectDisplayID: CGRect] {
        floatingIndicatorTracker.hitAreas
    }

    func updateFloatingIndicatorHighlight(screenId: CGDirectDisplayID?) {
        // Unconditional for the same reason as the add-zone highlight above.
        floatingIndicatorTracker.highlighted = screenId
        floatingIndicatorManager.updateDragHighlight(screenId: screenId)
    }

    // MARK: - Resize Handles

    fileprivate struct FrontmostManagedWindowContext {
        let windowId: Int
        let zoneKey: ZoneKey
        let frame: CGRect
    }

    private func tiledManagedWindowContexts(
        context: ScreenContext,
        excluding excludedWindowIds: Set<Int>,
        windowOverlapAllowance: CGFloat
    ) -> [ZoneResizeHandleAvoidanceContext] {
        context.zoneController.allZones.compactMap { zone in
            guard let windowId = zone.occupantWindowId,
                  !excludedWindowIds.contains(windowId),
                  let managed = windowController.window(withId: windowId) else {
                return nil
            }
            let frame = windowController.actualFrameInScreenCoordinates(for: managed, on: context.descriptor)
            let avoidFrame = ZoneResizeHandleGeometry.insetAvoidanceFrame(
                frame,
                by: windowOverlapAllowance
            )
            return ZoneResizeHandleAvoidanceContext(zoneIndex: zone.index, avoidFrame: avoidFrame)
        }
    }

    private func adjacentPlaceholderFrames(
        for separator: ZoneLayout.Separator,
        on screenId: CGDirectDisplayID,
        context: ScreenContext
    ) -> [CGRect] {
        // Every zone borders the vertical between-columns bar; an in-column bar borders
        // only the two zones stacked on its side.
        let adjacentZones: [Zone]
        switch separator.id {
        case .vertical:
            adjacentZones = context.zoneController.allZones
        case .horizontal(let side):
            adjacentZones = context.zoneController.allZones.filter { $0.side == side }
        }

        return adjacentZones.compactMap { zone in
            let key = zoneKey(for: screenId, index: zone.index)
            guard placeholderCoordinator.hasPlaceholder(for: key) else {
                return nil
            }
            return frameWithMargin(for: zone, in: context.zoneController)
        }
    }

    private func pinnedResizeHandleContext(
        for separator: ZoneLayout.Separator,
        on screenId: CGDirectDisplayID,
        context: ScreenContext
    ) -> ZoneResizeHandlePinnedContext? {
        guard isResizeHandlePinnedModeActive(on: screenId) else {
            return nil
        }
        return ZoneResizeHandlePinnedContext(
            separator: separator,
            adjacentPlaceholderFrames: adjacentPlaceholderFrames(
                for: separator,
                on: screenId,
                context: context
            )
        )
    }

    /// Outcome of resolving the frontmost managed window for resize-bar avoidance.
    /// The `.none` case carries a short reason so the log can explain why no avoidance frame
    /// was applied (and hence why a bar may have remained visible).
    fileprivate enum FrontmostManagedWindowResolution {
        case resolved(FrontmostManagedWindowContext)
        case none(reason: String)
    }

    fileprivate func resolveFrontmostManagedWindow(windowIdOverride: Int? = nil) -> FrontmostManagedWindowResolution {
        if zoneResizeDragInProgress {
            return .none(reason: "zone-resize-drag-in-progress")
        }
        guard let windowId = windowIdOverride ?? currentFrontmostManagedWindowId else {
            return .none(reason: "no-frontmost-id")
        }
        guard let managed = windowController.window(withId: windowId) else {
            return .none(reason: "window-not-tracked:\(windowId)")
        }
        guard let zoneKey = zoneKey(forManagedWindow: managed) else {
            return .none(reason: "window-not-in-zone:\(windowId)")
        }
        guard let descriptor = descriptor(for: zoneKey.screenId) else {
            return .none(reason: "no-descriptor-for-screen:displayId=\(zoneKey.screenId)")
        }
        let frame = windowController.actualFrameInScreenCoordinates(for: managed, on: descriptor).standardized
        return .resolved(FrontmostManagedWindowContext(windowId: windowId, zoneKey: zoneKey, frame: frame))
    }

    internal func refreshResizeHandles() {
        refreshResizeHandles(frontmostWindowIdOverride: nil)
    }

    internal func refreshResizeHandles(frontmostWindowIdOverride: Int?) {
        prunePinnedResizeBarScreens(reason: "refresh")
        var descriptors: [ZoneSeparatorDescriptor] = []
        let frontmostResolution = resolveFrontmostManagedWindow(windowIdOverride: frontmostWindowIdOverride)
        let frontmostManagedWindow: FrontmostManagedWindowContext? = {
            if case let .resolved(context) = frontmostResolution { return context }
            return nil
        }()
        let frontmostNoneReason: String? = {
            if case let .none(reason) = frontmostResolution { return reason }
            return nil
        }()
        let windowOverlapAllowance: CGFloat = zoneMargin
        // Zonogy's own content windows float over the bars' display, so the bars keep clear of
        // them. During a resize drag nothing clips the dragged bar.
        let ownWindowCocoaFrames = zoneResizeDragInProgress ? [] : OwnContentWindows.visibleFrames

        for (screenId, context) in screenContexts {
            let screenLabel = screenContextStore.logDescription(for: screenId)
            if isScreenPausedForFullScreen(screenId) {
                emitResizeHandleLogIfChanged(
                    screenId: screenId,
                    lines: ["ResizeBars refresh skipped on \(screenLabel): full-screen-paused"]
                )
                continue
            }
            // Unmanaged focus always suppresses resize bars on that screen to avoid overlapping
            // windows we do not control; pinned mode remains armed but does not override this.
            if unmanagedFocusedWindowScreenId == screenId {
                emitResizeHandleLogIfChanged(
                    screenId: screenId,
                    lines: ["ResizeBars refresh skipped on \(screenLabel): unmanaged-window-focused"]
                )
                continue
            }
            let pinnedModeActive = isResizeHandlePinnedModeActive(on: screenId)

            // When the floating zone is occupied, hide only the bars that
            // the floating window actually overlaps (not all bars on the screen).
            // During a resize drag the dragged bar stays visible.
            let floatingZoneContext: ZoneResizeHandleFloatingZoneContext? = {
                guard !zoneResizeDragInProgress,
                      let occupant = floatingZoneOccupant(on: screenId) else {
                    return nil
                }
                let frame = windowController.actualFrameInScreenCoordinates(for: occupant, on: context.descriptor)
                let avoidFrame = ZoneResizeHandleGeometry.insetAvoidanceFrame(
                    frame,
                    by: windowOverlapAllowance
                )
                return ZoneResizeHandleFloatingZoneContext(avoidFrame: avoidFrame)
            }()

            let frontmostManagedWindowOnScreen = frontmostManagedWindow?.zoneKey.screenId == screenId ? frontmostManagedWindow : nil
            let revealedState = revealedActiveFitStates(on: screenId).first
            let activeFitContext: ZoneResizeHandleAvoidanceContext? = {
                guard let state = revealedState else {
                    return nil
                }
                let avoidFrame = ZoneResizeHandleGeometry.insetAvoidanceFrame(
                    state.revealFrame,
                    by: windowOverlapAllowance
                )
                return ZoneResizeHandleAvoidanceContext(zoneIndex: state.zoneKey.index, avoidFrame: avoidFrame)
            }()

            let managedContexts: [ZoneResizeHandleAvoidanceContext] = {
                if pinnedModeActive {
                    var excludedWindowIds: Set<Int> = []
                    if let revealedState {
                        excludedWindowIds.insert(revealedState.windowId)
                    }
                    return tiledManagedWindowContexts(
                        context: context,
                        excluding: excludedWindowIds,
                        windowOverlapAllowance: windowOverlapAllowance
                    )
                }

                guard let frontmostManagedWindowOnScreen else {
                    return []
                }
                let avoidFrame = ZoneResizeHandleGeometry.insetAvoidanceFrame(
                    frontmostManagedWindowOnScreen.frame,
                    by: windowOverlapAllowance
                )
                return [
                    ZoneResizeHandleAvoidanceContext(
                        zoneIndex: frontmostManagedWindowOnScreen.zoneKey.index,
                        avoidFrame: avoidFrame
                    )
                ]
            }()

            let ownWindowFrames = ownWindowCocoaFrames.map(context.descriptor.cocoaToScreen)

            var logLines: [String] = [
                "ResizeBars refresh on \(screenLabel): " +
                "frontmost=\(formatFrontmostForLog(onScreenContext: frontmostManagedWindowOnScreen, global: frontmostManagedWindow, globalNoneReason: frontmostNoneReason, screenId: screenId)); " +
                "floating=\(formatAvoidFrameForLog(floatingZoneContext?.avoidFrame)); " +
                "activeFit=\(formatActiveFitForLog(activeFitContext)); " +
                "pinned=\(pinnedModeActive ? "yes" : "no"); " +
                "managedAvoid=\(formatManagedContextsForLog(managedContexts)); " +
                "ownWindows=[\(ownWindowFrames.map(formatRectForLog).joined(separator: ", "))]"
            ]

            let separators = context.zoneController.separators()

            for sep in separators {
                let pinnedContext = pinnedResizeHandleContext(
                    for: sep,
                    on: screenId,
                    context: context
                )
                let originalFrame = sep.frame
                guard let frame = ZoneResizeHandleVisibilityPolicy.adjustedSeparatorFrame(
                    sep,
                    activeFitContext: activeFitContext,
                    managedContexts: managedContexts,
                    floatingZoneContext: floatingZoneContext,
                    ownWindowFrames: ownWindowFrames,
                    pinnedContext: pinnedContext
                ) else {
                    logLines.append(
                        "  separator \(sep.id.logLabel) @\(formatRectForLog(originalFrame)) -> hidden"
                    )
                    continue
                }

                let outcome: String
                if frame.equalTo(originalFrame.standardized) {
                    outcome = "kept"
                } else {
                    outcome = "clipped to \(formatRectForLog(frame))"
                }
                logLines.append(
                    "  separator \(sep.id.logLabel) @\(formatRectForLog(originalFrame)) -> \(outcome)"
                )

                descriptors.append(ZoneSeparatorDescriptor(
                    screenId: screenId,
                    id: sep.id,
                    frame: frame,
                    screenCocoaBounds: context.descriptor.cocoaBounds
                ))
            }

            emitResizeHandleLogIfChanged(screenId: screenId, lines: logLines)
        }

        resizeHandleManager.present(over: descriptors)
    }

    // MARK: - Resize-handle log formatters

    /// Logs the supplied lines only when the per-screen fingerprint changed since the previous refresh.
    /// Refreshes that produce identical inputs and per-separator outcomes are suppressed so the
    /// log stays readable during sync/focus bursts.
    fileprivate func emitResizeHandleLogIfChanged(screenId: CGDirectDisplayID, lines: [String]) {
        let fingerprint = lines.joined(separator: "\n")
        if lastLoggedResizeHandleFingerprint[screenId] == fingerprint {
            return
        }
        lastLoggedResizeHandleFingerprint[screenId] = fingerprint
        for line in lines {
            Logger.debug(line)
        }
    }

    fileprivate func formatRectForLog(_ rect: CGRect) -> String {
        String(format: "(%.0f,%.0f,%.0f,%.0f)", rect.minX, rect.minY, rect.width, rect.height)
    }

    fileprivate func formatAvoidFrameForLog(_ rect: CGRect?) -> String {
        guard let rect else { return "none" }
        return formatRectForLog(rect)
    }

    fileprivate func formatActiveFitForLog(_ context: ZoneResizeHandleAvoidanceContext?) -> String {
        guard let context else { return "none" }
        return "zone \(context.zoneIndex) @\(formatRectForLog(context.avoidFrame))"
    }

    fileprivate func formatManagedContextsForLog(_ contexts: [ZoneResizeHandleAvoidanceContext]) -> String {
        guard !contexts.isEmpty else { return "none" }
        let pieces = contexts.map { "zone \($0.zoneIndex) @\(formatRectForLog($0.avoidFrame))" }
        return "[\(pieces.joined(separator: ", "))]"
    }

    /// Formats the frontmost-managed-window status for the per-screen header log.
    /// Reports either the on-screen frontmost frame, or — if the globally resolved frontmost is on a
    /// different screen / unresolved — the reason so we can tell why no managed avoid frame applies here.
    fileprivate func formatFrontmostForLog(
        onScreenContext: FrontmostManagedWindowContext?,
        global: FrontmostManagedWindowContext?,
        globalNoneReason: String?,
        screenId: CGDirectDisplayID
    ) -> String {
        if let onScreenContext {
            return "window \(onScreenContext.windowId) @\(formatRectForLog(onScreenContext.frame))"
        }
        if let global {
            let otherLabel = screenContextStore.logDescription(for: global.zoneKey.screenId)
            return "off-screen(window \(global.windowId) on \(otherLabel))"
        }
        return "none(\(globalNoneReason ?? "unknown"))"
    }
}
