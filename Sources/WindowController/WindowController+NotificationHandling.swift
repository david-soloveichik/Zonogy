import Foundation
import AppKit
import ApplicationServices

/// Accessibility notification registration and handling.
extension WindowController {
    /// Register accessibility notifications for a managed window.
    internal func registerAccessibilityNotifications(for managed: ManagedWindow, appElement: AXUIElement) {
        let element = managed.backing.element
        let pid = managed.backing.pid

        let bundleId = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        guard let observerSetup = accessibilityWatcher.ensureObserver(
            for: pid,
            appElement: appElement,
            bundleIdentifier: bundleId
        ) else {
            return
        }

        accessibilityWatcher.registerWindowNotifications(for: element, pid: pid)
        // Registrations the application could not complete are retried by the next capture of its
        // windows; without them the window's close would go unnoticed.
        if observerSetup.needsRetry || accessibilityWatcher.hasPendingWindowRegistrations(for: pid) {
            delegate?.windowCreationFailedRetryNeeded(forPid: pid)
        }
    }

    /// Refresh the per-window liveness timestamp used by `pruneDestroyedExternalWindows`.
    /// Receiving an AX notification (or completing any successful AX read) for a window
    /// is direct evidence that its element is still alive, so this lets the prune cache
    /// stay warm without needing a dedicated AX round trip on the next sync.
    ///
    /// `sourceElement` must be the AX element the signal was observed on. We require it
    /// to equal the window's currently-stored backing element so that a delayed
    /// notification arriving from a pre-rebind element does not falsely refresh the
    /// timestamp for the now-different backing.
    internal func noteWindowAliveFromAX(windowId: Int, sourceElement: AXUIElement) {
        guard let managed = windowRegistry.window(withId: windowId),
              CFEqual(managed.backing.element, sourceElement) else {
            return
        }
        lastConfirmedAliveAt[windowId] = Date()
    }

    /// Find a managed window matching an accessibility element.
    /// Pass `identifier` when the element's CGWindowID is already known, to save reading it again.
    internal func managedWindow(matching element: AXUIElement, identifier: ExternalWindowIdentifier? = nil) -> ManagedWindow? {
        let elementKey = AccessibilityElementKey(element: element)
        if let existing = externalWindowsByElement[elementKey] {
            return existing
        }
        if let identifier = identifier ?? externalIdentifier(for: element),
           let managed = externalWindows[identifier] {
            externalWindowsByElement[elementKey] = managed
            return managed
        }
        return nil
    }

    /// Handle an accessibility notification (called from observer callback).
    func handleAXNotification(element: AXUIElement, notification: CFString) {
        DispatchQueue.main.async { [weak self] in
            self?.handleAXNotificationOnMain(element: element, notification: notification)
        }
    }

    private func handleAXNotificationOnMain(element: AXUIElement, notification: CFString) {
        let notificationName = notification as String

        if delegate?.windowController(self, shouldIgnoreAXNotification: notificationName) == true {
            return
        }

        Logger.debug("AX notification received: \(notificationName)")

        if notificationName == axWindowCreatedNotificationName {
            handleWindowCreatedNotification(element: element)
            return
        }

        if notificationName == axMainWindowChangedNotificationName {
            handleMainWindowChangedNotification(element: element)
            return
        }

        if notificationName == "AXFocusedWindowChanged" {
            handleFocusedWindowChangedNotification(element: element)
            return
        }

        // A destroyed element can no longer report its CGWindowID, so a destroy matches a managed
        // window only through the element itself.
        let matchedWindow = notificationName == axDestroyedNotification
            ? externalWindowsByElement[AccessibilityElementKey(element: element)]
            : managedWindow(matching: element)
        guard let managed = matchedWindow else {
            var pid: pid_t = 0
            if AXUIElementGetPid(element, &pid) == .success, pid != getpid() {
                switch notificationName {
                case axMovedNotificationName:
                    delegate?.windowElementDidMove(element: element, pid: pid)
                case axResizedNotificationName:
                    delegate?.windowElementDidResize(element: element, pid: pid)
                case axDestroyedNotification:
                    accessibilityWatcher.removeWindowNotifications(for: element, pid: pid)
                    delegate?.windowElementDidClose(element: element, pid: pid)
                default:
                    break
                }
            }
            return
        }

        // Any notification we successfully resolved to a managed window is itself proof
        // that the window's AX element is alive — except the destroy notification, which
        // contradicts the signal. Refreshing here keeps the prune cache warm across the
        // long quiet periods between bursty ZoneSyncs.
        if notificationName != axDestroyedNotification {
            noteWindowAliveFromAX(windowId: managed.windowId, sourceElement: element)
        }

        switch notificationName {
        case axDestroyedNotification:
            Logger.debug("*** AXUIElementDestroyed notification received for window \(managed.windowId)")
            if stageWindowIfClosed(managed, staleElement: element, signal: "AXUIElementDestroyed") {
                delegate?.windowWillClose(windowId: managed.windowId)
            }

        case axMiniaturizedNotification:
            Logger.debug("External window \(managed.windowId) minimized")
            managed.backing.frameRestoreWatch = managed.cachedFrame.map { .minimized(frame: $0) } ?? .inactive
            managed.awaitsUnminimizePlacement = false
            delegate?.windowDidMiniaturize(windowId: managed.windowId)

        case axDeminiaturizedNotification:
            Logger.debug("External window \(managed.windowId) deminiaturized")
            managed.backing.frameRestoreWatch.didUnminimize(at: Date())
            // The moves and resizes of a pre-positioned window can all arrive while they are ignored
            // (see isProgrammaticUpdateOfUnplacedWindow), so remember the restored frame now.
            recordCachedFrame(for: managed)
            if let windowId = resolvedDeminiaturizedWindowIdForPlacement(managed: managed, element: element) {
                delegate?.windowDidDeminiaturize(windowId: windowId)
            }

        case axMovedNotificationName:
            handleWindowMovedNotification(managed: managed)

        case axResizedNotificationName:
            handleWindowResizedNotification(managed: managed)

        default:
            break
        }
    }

    /// Route a deminiaturized, unplaced native-tab candidate through the same replacement
    /// check used by created/focused windows before AppController places it. If the tab is
    /// adopted into an existing placed managed window, there is no new window to place. If the
    /// check cannot run yet (no live WindowServer frame, or the application is not answering),
    /// the capture that completes it places the window (see `awaitsUnminimizePlacement`).
    private func resolvedDeminiaturizedWindowIdForPlacement(
        managed: ManagedWindow,
        element: AXUIElement
    ) -> Int? {
        guard NativeTabReplacementPolicy.shouldEvaluateIncomingWindow(
            isPlacedInZone: managed.isPlacedInZone,
            isMinimized: false,
            nativeTabHandlingDisabled: nativeTabHandlingDisabled
        ) else {
            return managed.windowId
        }

        let pid = managed.backing.pid
        let appElement = accessibilityWatcher.applicationElement(for: pid)
        var needsCaptureRetry = false
        let resolved = captureWindowIfNeeded(
            element: element,
            pid: pid,
            appElement: appElement,
            allowReturningExisting: true,
            notifyDelegate: false,
            needsRetry: &needsCaptureRetry
        )

        if needsCaptureRetry {
            Logger.debug("AXWindowDeminiaturized: native-tab candidate \(managed.windowId) needs capture retry before placement")
            managed.awaitsUnminimizePlacement = true
            delegate?.windowCreationFailedRetryNeeded(forPid: pid)
            return nil
        }

        guard let resolved else {
            return managed.windowId
        }

        if resolved.windowId != managed.windowId {
            Logger.debug(
                "AXWindowDeminiaturized: native-tab candidate \(managed.windowId) was adopted by placed window \(resolved.windowId); skipping normal placement"
            )
            delegate?.windowDidAdoptNativeTabOnDeminiaturize(
                originalWindowId: managed.windowId,
                adoptedWindowId: resolved.windowId
            )
            return nil
        }

        return managed.windowId
    }

    /// Applies the destroy checks of `resolveWindowAfterAXFailure` to a window that `signal` suggests
    /// has closed, with AX absence authoritative, and stages it for deferred prune if they confirm it
    /// is gone. Staging precedes any close notification so deferred-prune-aware cleanup (e.g.
    /// remembered-size preservation) sees the pending entry; it may instead rebind a closed native-tab
    /// window to a surviving sibling. Returns true only when the window was staged.
    private func stageWindowIfClosed(_ managed: ManagedWindow, staleElement: AXUIElement, signal: String) -> Bool {
        let resolution = resolveWindowAfterAXFailure(
            managed: managed,
            staleElement: staleElement,
            reason: signal,
            confirmedAXAbsenceIsAuthoritative: true
        )
        if resolution == .preserve {
            delegate?.windowController(self, didDeferPruneForPidValidation: managed.backing.pid)
        }
        return resolution == .prune && stagePendingPrunedWindow(managed, reason: signal)
    }

    /// Stages the application's placed windows, other than `excludedWindowId`, that no longer have a
    /// live WindowServer frame (the windows native-tab replacement considers) and that the destroy
    /// checks confirm are gone. An application can show a new window before Zonogy learns that another
    /// of its windows closed: Keynote withdraws its theme chooser's frame as the new document arrives,
    /// while the chooser's destroy notification comes much later. Returns the staged window ids.
    func stageClosedWindowsWithoutLiveFrame(forPid pid: pid_t, excluding excludedWindowId: Int) -> [Int] {
        var stagedWindowIds: [Int] = []
        for managed in windowRegistry.allWindows
        where managed.backing.pid == pid && managed.windowId != excludedWindowId && managed.isPlacedInZone {
            guard WindowServerWindowList.frame(for: managed.backing.cgWindowId, ownerPid: pid) == nil else {
                continue
            }
            if stageWindowIfClosed(managed, staleElement: managed.backing.element, signal: "no-live-frame-before-new-window") {
                stagedWindowIds.append(managed.windowId)
            }
        }
        return stagedWindowIds
    }

    /// Preserve or repair a tracked window when its cached AX element may be stale.
    ///
    /// An AX failure reports that an *element* is unavailable, not necessarily that the
    /// window is gone. This gathers the WindowServer and fresh-element facts required by
    /// `SpuriousDestroyPolicy`, then keeps, repairs, or authoritatively prunes the record.
    /// Returns the applied liveness resolution so callers can schedule follow-up validation
    /// when AX is temporarily unavailable.
    internal func resolveWindowAfterAXFailure(
        managed: ManagedWindow,
        staleElement: AXUIElement,
        reason: String,
        knownWindowStillListed: Bool? = nil,
        confirmedAXAbsenceIsAuthoritative: Bool = false
    ) -> SpuriousDestroyPolicy.Resolution {
        let identifier = managed.externalIdentifier
        let windowStillListed: Bool
        if let knownWindowStillListed {
            windowStillListed = knownWindowStillListed
        } else {
            guard let queriedPresence = WindowServerWindowList.containsWindow(
                pid: identifier.pid,
                cgWindowId: identifier.cgWindowId
            ) else {
                Logger.debug(
                    "Deferring \(reason) for window \(managed.windowId): WindowServer list is temporarily unavailable"
                )
                return .preserve
            }
            windowStillListed = queriedPresence
        }

        // A truly destroyed element fails `_AXUIElementGetWindow`; a spurious notification
        // for a still-valid element resolves the same CGWindowID. Checking our current
        // element first means a purely spurious destroy (same element still works) keeps
        // the window in place instead of being treated as a recycle or a close.
        let currentElementResolves = windowStillListed && cgWindowIdWithStatus(
            for: managed.backing.element,
            pid: identifier.pid,
            context: "window-liveness-current"
        ).id.map { Int($0) == identifier.cgWindowId } ?? false

        // Only look for a recycled replacement when our element is dead but the window
        // remains. (Excluding the dead backing is belt-and-suspenders: a dead element
        // wouldn't resolve the CGWindowID anyway.)
        let appElement = accessibilityWatcher.applicationElement(for: identifier.pid)
        let replacementLookup: LiveWindowElementLookup = (windowStillListed && !currentElementResolves)
            ? liveWindowElement(
                forPid: identifier.pid,
                cgWindowId: identifier.cgWindowId,
                excluding: managed.backing.element,
                appElement: appElement
            )
            : .unavailable

        let replacement: AXUIElement?
        if case .found(let element) = replacementLookup {
            replacement = element
        } else {
            replacement = nil
        }

        switch SpuriousDestroyPolicy.resolve(
            windowStillListed: windowStillListed,
            currentElementResolves: currentElementResolves,
            replacementLookup: replacementLookup.policyValue,
            confirmedAXAbsenceIsAuthoritative: confirmedAXAbsenceIsAuthoritative
        ) {
        case .prune:
            // The closed-native-tab rebind runs in stagePendingPrunedWindow (the single prune
            // choke point), so both this notification path and the validation sweep are covered.
            if windowStillListed, replacementLookup.policyValue == .absent {
                Logger.debug(
                    "Treating \(reason) for window \(managed.windowId) as a real close: AX successfully enumerated pid \(identifier.pid) without CGWindowID \(identifier.cgWindowId), despite a retained WindowServer entry"
                )
            }
            return .prune

        case .keepCurrentElement:
            Logger.debug(
                "Ignoring \(reason) for window \(managed.windowId): current element still valid (CGWindowID \(identifier.cgWindowId))"
            )
            dropStaleElementMapping(staleElement, keeping: managed)
            return .keepCurrentElement

        case .rebindToReplacement:
            guard let replacement else {
                return .preserve
            }
            Logger.debug(
                "Ignoring \(reason) for window \(managed.windowId): window still present in WindowServer (CGWindowID \(identifier.cgWindowId)); rebinding to fresh AX element"
            )
            rebindElement(for: managed, newElement: replacement, appElement: appElement)
            return .rebindToReplacement

        case .preserve:
            if replacementLookup.policyValue == .absent {
                Logger.debug(
                    "Deferring \(reason) for window \(managed.windowId): AX no longer lists CGWindowID \(identifier.cgWindowId), but this validation path cannot treat AX absence as authoritative"
                )
            } else {
                Logger.debug(
                    "Deferring \(reason) for window \(managed.windowId): WindowServer still lists CGWindowID \(identifier.cgWindowId), but AX is temporarily unavailable"
                )
            }
            return .preserve
        }
    }

    /// Drop a stale `externalWindowsByElement` mapping for a (now dead) element when it
    /// is not the window's current backing, so a later queued notification can't dispatch
    /// lifecycle handling through it. `managedWindow(matching:)` can re-add such a mapping
    /// when it resolves a stale duplicate notification via PID + CGWindowID.
    private func dropStaleElementMapping(_ element: AXUIElement, keeping managed: ManagedWindow) {
        let staleKey = AccessibilityElementKey(element: element)
        guard staleKey != AccessibilityElementKey(element: managed.backing.element) else {
            return
        }
        externalWindowsByElement.removeValue(forKey: staleKey)
    }

    // MARK: - Notification Handlers

    private func handleWindowCreatedNotification(element: AXUIElement) {
        var pid: pid_t = 0
        let status = AXUIElementGetPid(element, &pid)
        guard status == .success, pid != getpid() else {
            return
        }

        if let bundleId = applicationExceptionPolicy.bundleIdentifier(ofPid: pid),
           applicationExceptionPolicy.ignoresApplication(forBundleIdentifier: bundleId) {
            return
        }

        // Get window title for debugging
        var titleValue: CFTypeRef?
        var windowTitle = "unknown"
        if AXCall.copyAttribute(element, kAXTitleAttribute as CFString, &titleValue) == .success,
           let title = titleValue as? String {
            windowTitle = title.isEmpty ? "(empty title)" : "\(private: title)"
        }

        Logger.debug("AXWindowCreated notification received for pid \(pid), window title: \(windowTitle)")

        let appElement = accessibilityWatcher.applicationElement(for: pid)

        // Check if this element belongs to an already-tracked window (same CGWindowID).
        // This commonly happens when macOS fires AXWindowCreated after an unminimize,
        // providing a fresh AXUIElement for the same window. We must rebind to keep
        // the stored element reference current for future AX operations (minimize, etc).
        // An unplaced native-tab candidate goes through capture instead, which resolves it.
        var isTrackedNativeTabCandidate = false
        if let identifier = externalIdentifier(for: element),
           let existing = externalWindows[identifier] {
            let isMinimized = ManagedWindow.isMinimizedPerAccessibility(element)
            guard NativeTabReplacementPolicy.shouldEvaluateIncomingWindow(
                isPlacedInZone: existing.isPlacedInZone,
                isMinimized: isMinimized,
                nativeTabHandlingDisabled: nativeTabHandlingDisabled
            ) else {
                rebindElement(for: existing, newElement: element, appElement: appElement)
                delegate?.windowElementDidCreate(element: element, pid: pid)
                return
            }
            isTrackedNativeTabCandidate = true
        }

        var needsCaptureRetry = false
        let capturedWindow = captureWindowIfNeeded(
            element: element,
            pid: pid,
            appElement: appElement,
            allowReturningExisting: isTrackedNativeTabCandidate,
            notifyDelegate: true,
            needsRetry: &needsCaptureRetry
        )

        if capturedWindow == nil {
            accessibilityWatcher.registerWindowNotifications(for: element, pid: pid)
        }
        delegate?.windowElementDidCreate(element: element, pid: pid)

        // A window that fails the management criteria fails them again, so only a transient
        // failure, or a notification registration the application could not complete, is retried.
        if needsCaptureRetry || accessibilityWatcher.hasPendingWindowRegistrations(for: pid) {
            Logger.debug("AXWindowCreated: capture of window '\(windowTitle)' for pid \(pid) needs a retry")
            delegate?.windowCreationFailedRetryNeeded(forPid: pid)
        }
    }

    private func handleMainWindowChangedNotification(element reportedElement: AXUIElement) {
        var pid: pid_t = 0
        let status = AXUIElementGetPid(reportedElement, &pid)

        var resolvedPid: pid_t?
        if status == .success {
            resolvedPid = pid
        } else if let managed = managedWindow(matching: reportedElement) {
            resolvedPid = managed.backing.pid
        }

        guard let targetPid = resolvedPid, targetPid != getpid() else {
            return
        }

        Logger.debug("AX main window changed for pid \(targetPid)")
        let element = focusTarget(for: reportedElement).window

        let appElement = accessibilityWatcher.applicationElement(for: targetPid)
        var focusedWindowId: Int?

        if status == .success {
            var needsCaptureRetry = false
            let captured = captureWindowIfNeeded(
                element: element,
                pid: targetPid,
                appElement: appElement,
                allowReturningExisting: true,
                notifyDelegate: true,
                needsRetry: &needsCaptureRetry
            )
            focusedWindowId = captured?.windowId
            if needsCaptureRetry {
                Logger.debug("AXMainWindowChanged: capture needs retry for pid \(targetPid)")
                delegate?.windowCreationFailedRetryNeeded(forPid: targetPid)
            }
        }
        // A capture that could not run (the application is not answering) still leaves the
        // window's record to answer from, as in the focused-window handler.
        if focusedWindowId == nil, let managed = managedWindow(matching: element) {
            focusedWindowId = managed.windowId
        }

        if let focusedWindowId {
            noteWindowAliveFromAX(windowId: focusedWindowId, sourceElement: element)
        } else {
            let bundleId = NSRunningApplication(processIdentifier: targetPid)?.bundleIdentifier ?? "unknown"
            Logger.debug("AXMainWindowChanged: unable to resolve focused window id for pid \(targetPid) (bundle: \(bundleId))")
        }
        delegate?.windowFocusChanged(pid: targetPid, focusedWindowId: focusedWindowId)
    }

    private func handleFocusedWindowChangedNotification(element reportedElement: AXUIElement) {
        // When focus changes, validate windows for the application
        // This catches window closures that didn't fire destroy notifications
        var pid: pid_t = 0
        let status = AXUIElementGetPid(reportedElement, &pid)
        if status == .success, pid != getpid() {
            Logger.debug("Focus changed in app pid \(pid), validating windows")
            let element = focusTarget(for: reportedElement).window
            var focusedWindowId: Int?
            let appElement = accessibilityWatcher.applicationElement(for: pid)
            var needsCaptureRetry = false
            let captured = captureWindowIfNeeded(
                element: element,
                pid: pid,
                appElement: appElement,
                allowReturningExisting: true,
                notifyDelegate: true,
                needsRetry: &needsCaptureRetry
            )
            if needsCaptureRetry {
                Logger.debug("AXFocusedWindowChanged: capture needs retry for pid \(pid)")
                delegate?.windowCreationFailedRetryNeeded(forPid: pid)
            }
            if let captured {
                focusedWindowId = captured.windowId
            } else if let managed = managedWindow(matching: element) {
                focusedWindowId = managed.windowId
            }
            if let focusedWindowId {
                noteWindowAliveFromAX(windowId: focusedWindowId, sourceElement: element)
            } else {
                let bundleId = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "unknown"
                Logger.debug("AXFocusedWindowChanged: unable to resolve focused window id for pid \(pid) (bundle: \(bundleId))")
            }
            delegate?.windowFocusChanged(pid: pid, focusedWindowId: focusedWindowId)
        }
    }

    /// Zonogy's own write to a window in no zone (pre-positioning a minimized window) needs no
    /// follow-up: the cached frame matters only once the window is placed, and a minimized window
    /// cannot be entering full screen. Reading the frame back would also wait on an application that
    /// may be busy restoring that very window.
    private func isProgrammaticUpdateOfUnplacedWindow(_ managed: ManagedWindow) -> Bool {
        programmaticUpdateWindowIds.contains(managed.windowId) && !managed.isPlacedInZone
    }

    /// An application can undo placement while its window is still marked as Zonogy's own
    /// update. Check before suppressing notifications and use the latest target, including
    /// any ActiveFit shift.
    private func undoFrameRestore(
        _ managed: ManagedWindow,
        frame: CGRect,
        previousFrame: CGRect?,
        mouse: MouseButtons.Snapshot
    ) -> Bool {
        guard managed.backing.frameRestoreWatch.isWatching, managed.isPlacedInZone,
              let requestedFrame = managed.requestedFrame,
              let screenId = managed.screenDisplayId,
              let screen = delegate?.screenDescriptor(for: screenId) else {
            return false
        }

        // An edge resize can also arrive as a move, particularly from the left or top edge.
        let cocoaFrame = CoordinateConversion.accessibilityToCocoa(accessibilityFrame: frame, primaryScreenBounds: primaryScreenBounds)
        let userGesture = currentDraggingWindowId == managed.windowId
            || WindowResizeHeuristics.isLikelyUserEdgeDragResize(mouse: mouse, cocoaFrame: cocoaFrame)
        guard managed.backing.frameRestoreWatch.consumeRestore(
            to: frame, from: previousFrame, requested: requestedFrame,
            tiled: managed.zoneIndex != nil, userGesture: userGesture, now: Date()
        ) else { return false }
        // Finder opens a tab moved to a new window right over the window it left, so merging the
        // tab back looks like a return to its opening frame. Handle a merge as one right away, even
        // while Zonogy's own update still suppresses the notification that reports it.
        let appElement = accessibilityWatcher.applicationElement(for: managed.backing.pid)
        if collapseIfMergedAsNativeTab(managed, at: frame, appElement: appElement) {
            return true
        }
        Logger.debug("External window \(managed.windowId) returned to \(frame); moving it back to \(requestedFrame)")
        moveWindow(managed, to: screen.accessibilityToScreen(requestedFrame), on: screen)
        // A focus change may already have clipped the separator around the misplaced window.
        delegate?.refreshResizeHandles()
        return true
    }

    private func handleWindowMovedNotification(managed: ManagedWindow) {
        guard !isProgrammaticUpdateOfUnplacedWindow(managed) else {
            Logger.debug("External window \(managed.windowId) moved (ignored programmatic update of a window in no zone)")
            return
        }
        // Sample the pointer before a potentially slow frame read, as on resize.
        let mouse = managed.backing.frameRestoreWatch.isWatching ? MouseButtons.snapshot() : nil
        // One frame read serves the cache, the log line, and the drag pipeline. Without it (the
        // application is not answering) there is nothing to act on.
        let previousFrame = managed.cachedFrame
        guard let accessibilityFrame = recordCachedFrame(for: managed) else {
            Logger.debug("External window \(managed.windowId) moved; frame unavailable, ignoring")
            return
        }
        if let mouse, undoFrameRestore(managed, frame: accessibilityFrame, previousFrame: previousFrame, mouse: mouse) {
            return
        }
        if programmaticUpdateWindowIds.contains(managed.windowId) {
            Logger.debug("External window \(managed.windowId) moved to \(accessibilityFrame) (ignored programmatic update)")
            return
        }

        Logger.debug("External window \(managed.windowId) moved to \(accessibilityFrame)")
        if ensureManualDragBegan(for: managed, frame: accessibilityFrame, previousFrame: previousFrame) {
            delegate?.windowManualMoveDidUpdate(windowId: managed.windowId, frame: accessibilityFrame)
        } else {
            // The application moved the window itself (not a Zonogy drag). Remember this so
            // immediate focus-driven layout checks can avoid fighting a still-settling move.
            lastExternalMoveByWindowId[managed.windowId] = Date()
            if collapseNativeTabSourceForAppGeometryChangeIfNeeded(
                managed,
                sourceFrame: accessibilityFrame,
                reason: "app-driven-move"
            ) {
                return
            }
            Logger.debug("External window \(managed.windowId) move not part of an active manual drag")
            delegate?.windowAppDrivenMoveDidUpdate(windowId: managed.windowId, frame: accessibilityFrame)
        }
    }

    private func handleWindowResizedNotification(managed: ManagedWindow) {
        guard !isProgrammaticUpdateOfUnplacedWindow(managed) else {
            Logger.debug("External window \(managed.windowId) resized (ignored programmatic update of a window in no zone)")
            return
        }
        // Taken before the frame read, which a busy app can stall for most of a second: by the
        // time the frame arrives, the drag behind this resize may be over.
        let mouse = MouseButtons.snapshot()
        // One frame read serves the cache and every consumer below.
        let previousFrame = managed.cachedFrame
        let accessibilityFrame = recordCachedFrame(for: managed)
        // Always check full-screen state on resize (even for programmatic updates of placed windows)
        // since entering/exiting full-screen fires resize notifications
        delegate?.windowDidResize(windowId: managed.windowId)

        // Without a frame (the application is not answering) there is nothing more to act on.
        guard let accessibilityFrame else {
            Logger.debug("External window \(managed.windowId) resized; frame unavailable, ignoring")
            return
        }
        if undoFrameRestore(managed, frame: accessibilityFrame, previousFrame: previousFrame, mouse: mouse) {
            return
        }
        guard !programmaticUpdateWindowIds.contains(managed.windowId) else {
            return
        }
        // While a manual drag is in flight, macOS can resize the window on its own — for
        // example clamping an oversized window to fit as it crosses between displays. These
        // are not user edge-drag resizes; treating them as such corrupts manual-resize state
        // and thrashes the resize bars. The move path already funnels into the drag pipeline
        // (ensureManualDragBegan); mirror that here by ignoring resizes for the dragged window.
        guard currentDraggingWindowId != managed.windowId else {
            Logger.debug("External window \(managed.windowId) resized during active drag; ignoring (OS-driven resize)")
            return
        }

        // Finder reports some last-tab merges as a resize of the source window rather than
        // a move. Collapse that native-tab source before manual-resize bookkeeping can mark
        // it detached in its old zone and later snap it back there.
        if collapseNativeTabSourceForAppGeometryChangeIfNeeded(
            managed,
            sourceFrame: accessibilityFrame,
            reason: "app-driven-resize"
        ) {
            return
        }

        Logger.debug("External window \(managed.windowId) resized (non-programmatic)")
        var screenFrame: CGRect = .zero
        if let screenId = managed.screenDisplayId,
           let descriptor = delegate?.screenDescriptor(for: screenId) {
            screenFrame = descriptor.accessibilityToScreen(accessibilityFrame)
        }
        delegate?.windowManualResizeDidEnd(
            windowId: managed.windowId,
            screenId: managed.screenDisplayId,
            frame: screenFrame,
            mouse: mouse
        )
    }

    private func collapseNativeTabSourceForAppGeometryChangeIfNeeded(
        _ managed: ManagedWindow,
        sourceFrame: CGRect?,
        reason: String
    ) -> Bool {
        let appElement = accessibilityWatcher.applicationElement(for: managed.backing.pid)
        return collapsePlacedNativeTabSourceIfNeeded(
            managed,
            sourceFrame: sourceFrame,
            appElement: appElement,
            reason: reason
        ) != nil
    }

    // MARK: - Element Rebinding

    /// Atomically rebind a managed window to a new AXUIElement (same CGWindowID).
    /// Called when macOS provides a fresh element for an already-tracked window
    /// (e.g. after a minimize→unminimize cycle fires AXWindowCreated).
    internal func rebindElement(for managed: ManagedWindow, newElement: AXUIElement, appElement: AXUIElement) {
        let oldKey = AccessibilityElementKey(element: managed.backing.element)
        let newKey = AccessibilityElementKey(element: newElement)

        guard oldKey != newKey else {
            // Same element instance; nothing to rebind.
            return
        }

        // 1. Tear down old element tracking
        removeAccessibilityTracking(for: managed)

        // 2. Update the managed window's backing element
        managed.backing.element = newElement

        // 3. Re-establish tracking with the new element
        externalWindowsByElement[newKey] = managed
        registerAccessibilityNotifications(for: managed, appElement: appElement)

        // 4. Drop any cached liveness result — it referred to the old AX element.
        lastConfirmedAliveAt.removeValue(forKey: managed.windowId)

        Logger.debug("Rebound AX element for window \(managed.windowId) (pid \(managed.backing.pid), CGWindowID \(managed.backing.cgWindowId))")
    }

    // MARK: - Cleanup

    /// Remove the backing element's notifications and every element mapped to the window, including
    /// those `managedWindow(matching:)` cached. Otherwise a late notification for an old element (of
    /// a closed window, or of a tab it no longer shows) would still find it.
    internal func removeAccessibilityTracking(for managed: ManagedWindow) {
        externalWindowsByElement = externalWindowsByElement.filter { $0.value !== managed }
        accessibilityWatcher.removeWindowNotifications(for: managed.backing.element, pid: managed.backing.pid)
    }
}
