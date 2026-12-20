/// Preserves a managed window and its zone across native tab merges, switches, and closes.
import ApplicationServices
import Foundation

extension WindowController {
    // MARK: - Tab merges

    @discardableResult
    internal func collapsePlacedNativeTabSourceIfNeeded(
        _ source: ManagedWindow,
        sourceFrame explicitSourceFrame: CGRect? = nil,
        appElement: AXUIElement,
        reason: String
    ) -> ManagedWindow? {
        guard !nativeTabHandlingDisabled, source.isPlacedInZone else {
            return nil
        }

        let sourceFrame = explicitSourceFrame ?? actualFrameInAccessibilityCoordinates(for: source)
        guard let sourceFrame, sourceFrame.width > 0, sourceFrame.height > 0 else {
            Logger.debug(
                "Native tab merge: source window \(source.windowId) (pid \(source.backing.pid), CGWindowID \(source.backing.cgWindowId)) has no usable frame; cannot collapse (reason: \(reason))"
            )
            return nil
        }

        guard let match = nativeTabMergeDestination(for: source, sourceFrame: sourceFrame) else {
            return nil
        }
        collapse(source, at: sourceFrame, into: match, appElement: appElement, reason: reason)
        return match.window
    }

    /// Collapses `source`, which just returned to an earlier frame, if that return is really a
    /// merge into another window of its application as a native tab: it landed on a placed
    /// sibling, and the two no longer both show on their own (the tab in the background has no
    /// live WindowServer frame). Two windows that both still show are separate windows stacked at
    /// one frame. Returns whether it collapsed.
    internal func collapseIfMergedAsNativeTab(_ source: ManagedWindow, at frame: CGRect, appElement: AXUIElement) -> Bool {
        guard !nativeTabHandlingDisabled,
              let match = nativeTabMergeDestination(for: source, sourceFrame: frame),
              !(showsOnItsOwn(source) && showsOnItsOwn(match.window)) else {
            return false
        }
        collapse(source, at: frame, into: match, appElement: appElement, reason: "frame-restore")
        return true
    }

    private func showsOnItsOwn(_ managed: ManagedWindow) -> Bool {
        WindowServerWindowList.frame(for: managed.backing.cgWindowId, ownerPid: managed.backing.pid) != nil
    }

    /// The destination keeps its `windowId` and zone and switches to the source tab, which a drop
    /// normally brings to the front, unless only the destination's tab still shows. The source is
    /// removed, so its zone empties.
    private func collapse(
        _ source: ManagedWindow,
        at sourceFrame: CGRect,
        into match: (window: ManagedWindow, frame: CGRect),
        appElement: AXUIElement,
        reason: String
    ) {
        let sourceIdentifier = source.externalIdentifier
        let destination = match.window
        let sourceWindowId = source.windowId
        let destinationWindowId = destination.windowId
        let destinationPreviousIdentifier = destination.externalIdentifier
        let sourceElement = source.backing.element

        Logger.debug(
            "Native tab merge: collapsing placed source window \(sourceWindowId) " +
            "(pid \(sourceIdentifier.pid), CGWindowID \(sourceIdentifier.cgWindowId), frame \(sourceFrame)) " +
            "into destination window \(destinationWindowId) " +
            "(CGWindowID \(destinationPreviousIdentifier.cgWindowId), match frame \(match.frame), reason: \(reason))"
        )

        let followsSource = showsOnItsOwn(source) || !showsOnItsOwn(destination)
        removeWindow(source)
        if followsSource {
            replaceTrackedWindowBacking(
                destination,
                newElement: sourceElement,
                newIdentifier: sourceIdentifier,
                appElement: appElement
            )
        }
        lastExternalMoveByWindowId[destinationWindowId] = Date()

        delegate?.windowController(
            self,
            didCollapseNativeTabSourceWindow: sourceWindowId,
            into: destinationWindowId
        )

        Logger.debug(
            "Native tab merge: preserved destination window \(destinationWindowId) in its zone " +
            "(pid \(sourceIdentifier.pid), CGWindowID \(destinationPreviousIdentifier.cgWindowId) -> \(destination.backing.cgWindowId)); " +
            "removed source window \(sourceWindowId)"
        )
    }

    /// The placed window of `source`'s application that `sourceFrame` lands on (see
    /// `NativeTabReplacementPolicy.mergeDestinationCandidate`), with the frame it matched.
    private func nativeTabMergeDestination(
        for source: ManagedWindow,
        sourceFrame: CGRect
    ) -> (window: ManagedWindow, frame: CGRect)? {
        let candidates = windowRegistry.allWindows
            .filter {
                $0.windowId != source.windowId &&
                $0.backing.pid == source.backing.pid &&
                $0.isPlacedInZone
            }
            .compactMap { managed -> NativeTabReplacementPolicy.Candidate? in
                guard let frame = nativeTabMergeDestinationFrame(for: managed) else {
                    return nil
                }
                return NativeTabReplacementPolicy.Candidate(
                    windowId: managed.windowId,
                    pid: managed.backing.pid,
                    cgWindowId: managed.backing.cgWindowId,
                    frame: frame,
                    isPlacedInZone: managed.isPlacedInZone
                )
            }

        guard let match = NativeTabReplacementPolicy.mergeDestinationCandidate(
                  sourcePid: source.backing.pid,
                  sourceCgWindowId: source.backing.cgWindowId,
                  sourceFrame: sourceFrame,
                  candidates: candidates
              ),
              let destination = windowRegistry.window(withId: match.windowId) else {
            return nil
        }
        return (destination, match.frame)
    }

    private func nativeTabMergeDestinationFrame(for managed: ManagedWindow) -> CGRect? {
        if let liveFrame = WindowServerWindowList.frame(
            for: managed.backing.cgWindowId,
            ownerPid: managed.backing.pid
        ), liveFrame.width > 0, liveFrame.height > 0 {
            return liveFrame
        }

        if let accessibilityFrame = actualFrameInAccessibilityCoordinates(for: managed),
           accessibilityFrame.width > 0,
           accessibilityFrame.height > 0 {
            return accessibilityFrame
        }

        if let cachedFrame = managed.cachedFrame,
           cachedFrame.width > 0,
           cachedFrame.height > 0 {
            return cachedFrame
        }

        return nil
    }

    // MARK: - Tab switches

    internal func replaceNativeTabBackingIfNeeded(
        element: AXUIElement,
        identifier: ExternalWindowIdentifier,
        appElement: AXUIElement,
        incomingFrame: CGRect
    ) -> ManagedWindow? {
        let samePidWindows = windowRegistry.allWindows
            .filter { $0.backing.pid == identifier.pid }
            .sorted { $0.windowId < $1.windowId }

        Logger.debug(
            "Native tab replacement: evaluating \(samePidWindows.count) same-pid managed window(s) for incoming pid \(identifier.pid), CGWindowID \(identifier.cgWindowId), frame \(incomingFrame)"
        )

        var candidates: [NativeTabReplacementPolicy.Candidate] = []
        for managed in samePidWindows {
            let placement = nativeTabPlacementDescription(for: managed)

            guard managed.backing.cgWindowId != identifier.cgWindowId else {
                Logger.debug(
                    "Native tab replacement: skipping managed window \(managed.windowId) (\(placement)); same CGWindowID \(identifier.cgWindowId)"
                )
                continue
            }

            guard managed.isPlacedInZone else {
                Logger.debug(
                    "Native tab replacement: skipping managed window \(managed.windowId) (CGWindowID \(managed.backing.cgWindowId)); not placed in any zone"
                )
                continue
            }

            // A placed window that still exposes a live WindowServer frame is a genuinely separate
            // live window, not a switched-away tab. On a real tab switch the old tab's WindowServer
            // frame is withdrawn before the new tab's is exposed (verified across TextEdit/Terminal/
            // Finder via the same notifications we observe), so the switched-away tab has no live
            // frame by the time we get here. Matching a still-live window would be a false positive
            // (two distinct windows that merely share a frame), so only a window whose live frame is
            // gone — read from its Accessibility frame — is an eligible replacement target.
            if let liveFrame = WindowServerWindowList.frame(
                for: managed.backing.cgWindowId,
                ownerPid: managed.backing.pid
            ) {
                // Diagnostic so each skip self-classifies: if the incoming window sits at a
                // different position than this placed window (its live or remembered frame), they
                // are genuinely separate windows and the skip is correct. If they coincide, this is
                // either two distinct windows sharing a frame (still correct to skip) or a
                // same-group tab whose background frame reappeared before we evaluated — a missed
                // adoption worth investigating.
                let cachedFrame = managed.cachedFrame
                let coincides = NativeTabReplacementPolicy.positionAndWidthCoincide(incomingFrame, liveFrame)
                    || (cachedFrame.map { NativeTabReplacementPolicy.positionAndWidthCoincide(incomingFrame, $0) } ?? false)
                Logger.debug(
                    "Native tab replacement: skipping managed window \(managed.windowId) (\(placement), CGWindowID \(managed.backing.cgWindowId)); still exposes a live WindowServer frame. " +
                    "incoming=\(incomingFrame) live=\(liveFrame) cached=\(cachedFrame.map { "\($0)" } ?? "nil"); " +
                    (coincides
                        ? "frames COINCIDE -> separate windows sharing a frame (correct) OR a missed same-group adoption (investigate)"
                        : "frames DIFFER -> genuinely separate windows, skip is correct")
                )
                continue
            }

            // A minimized window has no live frame either, but it is no switched-away tab: Zonogy
            // places a window it unminimizes before the window shows (a WinShot restore, say), while
            // a window of the same application that it displaced can still show at that frame.
            if managed.isMinimizedPerAccessibility {
                Logger.debug(
                    "Native tab replacement: skipping managed window \(managed.windowId) (\(placement), CGWindowID \(managed.backing.cgWindowId)); minimized"
                )
                continue
            }

            let accessibilityFrame = managed.actualFrame
            let candidateFrame: CGRect
            let candidateFrameSource: String
            if accessibilityFrame.width > 0, accessibilityFrame.height > 0 {
                candidateFrame = accessibilityFrame
                candidateFrameSource = "ManagedWindow.actualFrame (live WindowServer frame withdrawn)"
            } else if let cachedFrame = managed.cachedFrame,
                      cachedFrame.width > 0,
                      cachedFrame.height > 0 {
                candidateFrame = cachedFrame
                candidateFrameSource = "managed.cachedFrame (live WindowServer frame withdrawn, AX frame unavailable)"
            } else {
                Logger.debug(
                    "Native tab replacement: skipping managed window \(managed.windowId) (\(placement), CGWindowID \(managed.backing.cgWindowId)); no live WindowServer frame, ManagedWindow.actualFrame unavailable, and cachedFrame unavailable"
                )
                continue
            }
            Logger.debug(
                "Native tab replacement: managed window \(managed.windowId) (\(placement), CGWindowID \(managed.backing.cgWindowId)) eligible via \(candidateFrameSource): \(candidateFrame)"
            )

            let coincides = NativeTabReplacementPolicy.positionAndWidthCoincide(incomingFrame, candidateFrame)
            let deltaDescription = nativeTabFrameDeltaDescription(incomingFrame: incomingFrame, candidateFrame: candidateFrame)
            if coincides {
                Logger.debug(
                    "Native tab replacement: managed window \(managed.windowId) (\(placement), CGWindowID \(managed.backing.cgWindowId)) is a coincident candidate using \(candidateFrameSource); candidate frame \(candidateFrame); \(deltaDescription)"
                )
            } else {
                Logger.debug(
                    "Native tab replacement: managed window \(managed.windowId) (\(placement), CGWindowID \(managed.backing.cgWindowId)) rejected by frame check using \(candidateFrameSource); candidate frame \(candidateFrame); \(deltaDescription)"
                )
                continue
            }

            candidates.append(NativeTabReplacementPolicy.Candidate(
                windowId: managed.windowId,
                pid: managed.backing.pid,
                cgWindowId: managed.backing.cgWindowId,
                frame: candidateFrame,
                isPlacedInZone: managed.isPlacedInZone
            ))
        }

        guard !candidates.isEmpty else {
            Logger.debug(
                "Native tab replacement: no coincident candidates for incoming pid \(identifier.pid), CGWindowID \(identifier.cgWindowId); normal capture path will continue"
            )
            return nil
        }

        guard let match = NativeTabReplacementPolicy.replacementCandidate(
            incomingPid: identifier.pid,
            incomingCgWindowId: identifier.cgWindowId,
            incomingFrame: incomingFrame,
            candidates: candidates
        ),
              let managed = windowRegistry.window(withId: match.windowId) else {
            Logger.debug(
                "Native tab replacement: policy returned no live managed match from \(candidates.count) coincident candidate(s) for incoming pid \(identifier.pid), CGWindowID \(identifier.cgWindowId); normal capture path will continue"
            )
            return nil
        }

        let previousIdentifier = managed.externalIdentifier
        replaceTrackedWindowBacking(
            managed,
            newElement: element,
            newIdentifier: identifier,
            appElement: appElement
        )

        Logger.debug(
            "Native tab replacement: preserved managed window \(managed.windowId) in its existing zone " +
            "(pid \(identifier.pid), CGWindowID \(previousIdentifier.cgWindowId) -> \(identifier.cgWindowId), " +
            "old frame: \(match.frame), new frame: \(incomingFrame))"
        )

        return managed
    }

    private func nativeTabPlacementDescription(for managed: ManagedWindow) -> String {
        let screenDescription = managed.screenDisplayId.map { ScreenContextStore.logDescription(for: $0) } ?? "unknown screen"
        if let zoneIndex = managed.zoneIndex {
            return "zone \(zoneIndex) on \(screenDescription)"
        }
        if managed.isInFloatingZone {
            return "floating zone on \(screenDescription)"
        }
        return "not placed"
    }

    private func nativeTabFrameDeltaDescription(incomingFrame: CGRect, candidateFrame: CGRect) -> String {
        let dx = abs(incomingFrame.minX - candidateFrame.minX)
        let dy = abs(incomingFrame.minY - candidateFrame.minY)
        let dw = abs(incomingFrame.width - candidateFrame.width)
        let dh = abs(incomingFrame.height - candidateFrame.height)
        return "deltas x=\(formatNativeTabDelta(dx)), y=\(formatNativeTabDelta(dy)), width=\(formatNativeTabDelta(dw)), height=\(formatNativeTabDelta(dh)) " +
            "(limits x/y/width<=\(formatNativeTabDelta(NativeTabReplacementPolicy.frameTolerance)); height not checked for adoption)"
    }

    private func formatNativeTabDelta(_ value: CGFloat) -> String {
        String(format: "%.1f", Double(value))
    }

    // MARK: - Tab closes

    /// When a placed managed window is being pruned — its backing tab is gone or no longer resolves
    /// to a live AX element — but other tabs of the same window survive, rebind it to a surviving
    /// sibling (same process, coincident with its cached frame) so it keeps its `windowId` and zone
    /// instead of being pruned. Called from `stagePendingPrunedWindow` for the `AXUIElementDestroyed`
    /// notification and per-pid validation (the global validation sweep opts out via
    /// `allowNativeTabRebind`), whether the closed `CGWindowID` has vanished from the window list or
    /// merely no longer resolves to an element.
    /// Returns true when a sibling was adopted; false when the window should be pruned.
    internal func rebindClosedNativeTabWindowIfPossible(_ managed: ManagedWindow) -> Bool {
        guard !nativeTabHandlingDisabled, managed.isPlacedInZone else {
            return false
        }

        let identifier = managed.externalIdentifier
        guard let cachedFrame = managed.cachedFrame, cachedFrame.width > 0, cachedFrame.height > 0 else {
            Logger.debug("Native tab close: window \(managed.windowId) (pid \(identifier.pid), CGWindowID \(identifier.cgWindowId)) has no cached frame; cannot match a surviving sibling")
            return false
        }

        let appElement = accessibilityWatcher.applicationElement(for: identifier.pid)
        let siblings = nativeTabSiblingCandidates(
            pid: identifier.pid,
            excludingCgWindowId: identifier.cgWindowId,
            excludingElement: managed.backing.element,
            appElement: appElement
        )

        guard let match = NativeTabReplacementPolicy.bestSibling(
                  matching: cachedFrame,
                  among: siblings.map { $0.candidate }
              ),
              let adopted = siblings.first(where: { $0.candidate.cgWindowId == match.cgWindowId }) else {
            Logger.debug(
                "Native tab close: no surviving sibling coincident with cached frame \(cachedFrame) for window \(managed.windowId) (pid \(identifier.pid), closed CGWindowID \(identifier.cgWindowId), \(siblings.count) sibling candidate(s))"
            )
            return false
        }

        let newIdentifier = ExternalWindowIdentifier(pid: identifier.pid, cgWindowId: match.cgWindowId)
        replaceTrackedWindowBacking(
            managed,
            newElement: adopted.element,
            newIdentifier: newIdentifier,
            appElement: appElement
        )
        Logger.debug(
            "Native tab close: rebound window \(managed.windowId) to surviving sibling " +
            "(pid \(identifier.pid), CGWindowID \(identifier.cgWindowId) -> \(match.cgWindowId), " +
            "cached frame \(cachedFrame), sibling frame \(match.frame))"
        )
        return true
    }

    /// Enumerate the application's current windows (excluding `excludingElement` and
    /// `excludingCgWindowId`) as `SiblingCandidate`s paired with their live AX elements. Only a
    /// window with a live WindowServer frame — the on-screen tab — qualifies.
    private func nativeTabSiblingCandidates(
        pid: pid_t,
        excludingCgWindowId: Int,
        excludingElement: AXUIElement,
        appElement: AXUIElement
    ) -> [(element: AXUIElement, candidate: NativeTabReplacementPolicy.SiblingCandidate)] {
        var windowsObject: CFTypeRef?
        let status = AXCall.copyAttribute(appElement, kAXWindowsAttribute as CFString, &windowsObject)
        guard status == .success, let windowsObject else {
            return []
        }

        let excludedKey = AccessibilityElementKey(element: excludingElement)
        var results: [(element: AXUIElement, candidate: NativeTabReplacementPolicy.SiblingCandidate)] = []
        for element in windowElements(from: windowsObject) {
            guard AccessibilityElementKey(element: element) != excludedKey else {
                continue
            }
            // Never steal a window Zonogy already manages in a zone of its own; only untracked tabs
            // or redundant unplaced duplicates of this tab group are valid rebind targets.
            if let tracked = managedWindow(matching: element), tracked.isPlacedInZone {
                continue
            }
            guard let cgWindowId = cgWindowIdWithStatus(for: element, pid: pid, context: "native-tab-close-sibling").id else {
                continue
            }
            let cgWindowIdInt = Int(cgWindowId)
            guard cgWindowIdInt != excludingCgWindowId else {
                continue
            }

            // Require a live WindowServer frame — the on-screen tab. A background or switched-away
            // tab still appears in the window list but has no live frame, so rebinding to it would
            // wrongly hold the zone on a whole-window close.
            guard let wsFrame = WindowServerWindowList.frame(for: cgWindowIdInt, ownerPid: pid) else {
                continue
            }

            results.append((element, NativeTabReplacementPolicy.SiblingCandidate(cgWindowId: cgWindowIdInt, frame: wsFrame)))
        }
        return results
    }

    // MARK: - Adopting a tab

    /// Drop a redundant managed window that already tracks `element` before another window adopts
    /// it as its new native-tab backing. The redundant window is always an unplaced duplicate of
    /// the same tab group — the switch path only adopts an unplaced incoming window, and the close
    /// path filters out siblings placed in a zone of their own — so removing it never vacates a zone.
    /// Returns the dropped window's id.
    private func dropRedundantManagedWindow(for element: AXUIElement, keeping managed: ManagedWindow) -> Int? {
        guard let redundant = managedWindow(matching: element),
              redundant.windowId != managed.windowId else {
            return nil
        }
        // Defensive: callers only ever route unplaced duplicates here (switch adopts an unplaced
        // incoming window; close filters out siblings placed in a zone). Never vacate a zone.
        guard !redundant.isPlacedInZone else {
            Logger.debug("Native tab replacement: refusing to drop placed managed window \(redundant.windowId) as a redundant backing for window \(managed.windowId)")
            return nil
        }
        Logger.debug(
            "Native tab replacement: removing redundant unplaced managed window \(redundant.windowId) " +
            "(pid \(redundant.backing.pid), CGWindowID \(redundant.backing.cgWindowId)) before window \(managed.windowId) adopts its tab"
        )
        removeWindow(redundant)
        return redundant.windowId
    }

    private func replaceTrackedWindowBacking(
        _ managed: ManagedWindow,
        newElement: AXUIElement,
        newIdentifier: ExternalWindowIdentifier,
        appElement: AXUIElement
    ) {
        // If the new backing element/CGWindowID is itself an already-tracked (unplaced) managed
        // window, drop that duplicate first so we never leave two managed windows sharing a backing.
        let droppedWindowId = dropRedundantManagedWindow(for: newElement, keeping: managed)

        let previousIdentifier = managed.externalIdentifier
        removeAccessibilityTracking(for: managed)
        externalWindows.removeValue(forKey: previousIdentifier)
        clearBackingScopedState(for: managed.windowId, reason: "native-tab-replacement")

        managed.backing = ManagedWindowBacking(
            element: newElement,
            pid: newIdentifier.pid,
            cgWindowId: newIdentifier.cgWindowId
        )

        externalWindowsByElement[AccessibilityElementKey(element: newElement)] = managed
        externalWindows[newIdentifier] = managed
        registerAccessibilityNotifications(for: managed, appElement: appElement)

        // Refresh the cached frame from the new backing so a later tab-close rebind matches where
        // the window actually sits, even before the next move/resize notification arrives.
        recordCachedFrame(for: managed)
        delegate?.windowDidReplaceNativeTabBacking(windowId: managed.windowId, droppedWindowId: droppedWindowId)
    }
}
