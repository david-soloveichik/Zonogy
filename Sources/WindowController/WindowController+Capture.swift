/// Discovers application windows, registers them, and refreshes their Accessibility information.
import Foundation
import AppKit
import ApplicationServices

/// Result of a fresh application-wide AX lookup for one tracked CGWindowID.
enum LiveWindowElementLookup {
    case found(AXUIElement)
    case absent
    case unavailable

    var policyValue: SpuriousDestroyPolicy.ReplacementLookup {
        switch self {
        case .found:
            return .available
        case .absent:
            return .absent
        case .unavailable:
            return .unavailable
        }
    }
}

extension WindowController {
    /// Attempt to capture the focused window for the specified process identifier.
    /// Returns the managed wrapper if successful.
    func captureFocusedWindow(pid: pid_t, allowCreating: Bool = true) -> ManagedWindow? {
        guard let application = NSRunningApplication(processIdentifier: pid) else {
            Logger.debug("No running application for pid \(pid); cannot capture focused window")
            return nil
        }
        return captureFocusedWindow(application: application, allowCreating: allowCreating)
    }

    /// Attempt to return the focused window for the specified pid if it is already tracked.
    /// Does not create new ManagedWindow instances.
    func focusedWindowIfTracked(pid: pid_t) -> ManagedWindow? {
        let managed = captureFocusedWindow(pid: pid, allowCreating: false)
        if let managed {
            let screenDescription = managed.screenDisplayId.map { ScreenContextStore.logDescription(for: $0) } ?? "unknown-screen"
            Logger.debug(
                "focusedWindowIfTracked: pid \(pid) -> window \(managed.windowId) (zone: \(managed.zoneIndex.map(String.init) ?? "none"), \(screenDescription))"
            )
        } else {
            Logger.debug("focusedWindowIfTracked: pid \(pid) has no tracked focused window (or focused window is unavailable)")
        }
        return managed
    }

    func captureFocusedWindow(application: NSRunningApplication, allowCreating: Bool) -> ManagedWindow? {
        guard ensureAccessibilityPermissions() else {
            Logger.debug("Accessibility permissions missing; cannot capture focused window for pid \(application.processIdentifier)")
            return nil
        }

        if let bundleId = applicationExceptionPolicy.bundleIdentifier(of: application),
           applicationExceptionPolicy.ignoresApplication(forBundleIdentifier: bundleId) {
            Logger.debug("Skipping capture for ignored bundle \(bundleId)")
            return nil
        }

        let pid = application.processIdentifier
        if pid == getpid() {
            Logger.debug("Requested capture for Zonogy; nothing to capture")
            return nil
        }

        let focused = focusedWindowElement(pid: pid)
        guard let windowElement = focused.element else {
            // A status of success means the focused element is not a window element.
            let bundleId = application.bundleIdentifier ?? "unknown"
            Logger.debug(
                "Failed to obtain focused window for pid \(pid) (bundle: \(bundleId), active: \(application.isActive), hidden: \(application.isHidden), finishedLaunching: \(application.isFinishedLaunching)) (AX error \(focused.status.logDescription))"
            )
            return nil
        }

        let focusedExisting = managedWindow(matching: windowElement)

        if let focusedExisting, focusedExisting.isPlacedInZone {
            Logger.debug("captureFocusedWindow: returning existing managed window \(focusedExisting.windowId) for pid \(pid)")
            return focusedExisting
        }

        if !allowCreating,
           focusedExisting == nil {
            Logger.debug("captureFocusedWindow: focused window for pid \(pid) is not yet tracked and allowCreating=false")
            return nil
        }

        return captureWindowIfNeeded(
            element: windowElement,
            pid: pid,
            appElement: accessibilityWatcher.applicationElement(for: pid),
            allowReturningExisting: true,
            notifyDelegate: allowCreating
        )
    }

    /// Read an element's AX role, or nil if it cannot be read.
    internal func accessibilityRole(of element: AXUIElement) -> String? {
        var roleObject: CFTypeRef?
        guard AXCall.copyAttribute(element, kAXRoleAttribute as CFString, &roleObject) == .success else {
            return nil
        }
        return roleObject as? String
    }

    /// While a sheet (e.g. a save dialog) is open, the Accessibility API reports the sheet — not
    /// its window — as the application's focused window. This walks up a sheet element's parent
    /// chain (nested sheets included) to the window it belongs to, so focus-driven behavior
    /// applies to the window underneath. Returns that window and the sheets passed on the way,
    /// starting with `element`; nil when the element is not a sheet or no window ancestor is found.
    internal func sheetAncestry(of element: AXUIElement) -> (window: AXUIElement, sheets: [AXUIElement])? {
        guard accessibilityRole(of: element) == kAXSheetRole as String else {
            return nil
        }
        var current = element
        var sheets = [element]
        for _ in 0..<4 {
            var parentObject: CFTypeRef?
            guard AXCall.copyAttribute(current, kAXParentAttribute as CFString, &parentObject) == .success,
                  let parentObject,
                  CFGetTypeID(parentObject) == AXUIElementGetTypeID() else {
                return nil
            }
            let parent = unsafeBitCast(parentObject, to: AXUIElement.self)
            let role = accessibilityRole(of: parent)
            if role == kAXWindowRole as String {
                Logger.debug("AX focused element is a sheet; resolved its containing window")
                return (parent, sheets)
            }
            guard role == kAXSheetRole as String else {
                return nil
            }
            sheets.append(parent)
            current = parent
        }
        return nil
    }

    /// The application's focused window, with an open sheet resolved to the window it belongs to
    /// (see `focusTarget(for:)`); `sheets` holds that sheet and any it is nested on, and is empty
    /// when no sheet has focus. Nil element, with the request's status, when it cannot be read or
    /// is not a window element.
    internal func focusedWindowElement(pid: pid_t) -> (element: AXUIElement?, sheets: [AXUIElement], status: AXError) {
        var windowObject: CFTypeRef?
        let status = AXCall.copyAttribute(
            accessibilityWatcher.applicationElement(for: pid),
            kAXFocusedWindowAttribute as CFString,
            &windowObject
        )
        guard status == .success,
              let windowObject,
              CFGetTypeID(windowObject) == AXUIElementGetTypeID() else {
            return (nil, [], status)
        }
        let target = focusTarget(for: unsafeBitCast(windowObject, to: AXUIElement.self))
        return (target.window, target.sheets, status)
    }

    /// Resolves an element reported as a "focused window" to the element focus semantics should
    /// apply to: a sheet resolves to its containing window (with the sheets passed on the way);
    /// everything else resolves to itself, with no sheets.
    /// The fast path requires CFEqual identity with a tracked window's backing element (never
    /// true for a sheet). A dictionary hit alone is not enough — `managedWindow(matching:)`
    /// caches alias keys after `(pid, CGWindowID)` fallback, and apps are not guaranteed to
    /// report a distinct `CGWindowID` for a sheet, so an alias must not skip the sheet check.
    internal func focusTarget(for element: AXUIElement) -> (window: AXUIElement, sheets: [AXUIElement]) {
        if let managed = externalWindowsByElement[AccessibilityElementKey(element: element)],
           CFEqual(managed.backing.element, element) {
            return (element, [])
        }
        return sheetAncestry(of: element) ?? (element, [])
    }

    /// Capture all top-level windows for the specified application.
    /// - Parameters:
    ///   - application: The running application whose windows should be managed.
    ///   - notifyDelegate: When true, the delegate is notified for each newly captured window.
    ///   - allowExisting: When true, existing managed windows are included in the result.
    /// - Returns: Newly captured windows (and existing ones if requested) along with retry guidance.
    func captureWindows(
        for application: NSRunningApplication,
        notifyDelegate: Bool,
        allowExisting: Bool = false
    ) -> CaptureResult {
        guard ensureAccessibilityPermissions() else {
            return CaptureResult(windows: [], needsRetry: false)
        }

        guard application.processIdentifier != getpid() else {
            return CaptureResult(windows: [], needsRetry: false)
        }

        let bundleIdentifier = applicationExceptionPolicy.bundleIdentifier(of: application)
        if let bundleId = bundleIdentifier,
           applicationExceptionPolicy.ignoresApplication(forBundleIdentifier: bundleId) {
            return CaptureResult(windows: [], needsRetry: false)
        }

        let pid = application.processIdentifier
        let appElement = accessibilityWatcher.applicationElement(for: pid)

        var needsRetry = false
        if let observerResult = accessibilityWatcher.ensureObserver(for: pid, appElement: appElement, bundleIdentifier: bundleIdentifier) {
            needsRetry = observerResult.needsRetry
        } else {
            return CaptureResult(windows: [], needsRetry: true)
        }

        var windowsObject: CFTypeRef?
        let status = AXCall.copyAttribute(appElement, kAXWindowsAttribute as CFString, &windowsObject)
        if status != .success {
            let bundleDescription = bundleIdentifier ?? "unknown-bundle-identifier"
            Logger.debug("Failed to enumerate windows for pid \(pid) (bundle \(bundleDescription)) (AX error \(status.rawValue))")
            if status == .cannotComplete {
                needsRetry = true
            }
            return CaptureResult(windows: [], needsRetry: needsRetry)
        }
        guard let windowsObject else {
            let bundleDescription = bundleIdentifier ?? "unknown-bundle-identifier"
            Logger.debug("AX windows attribute returned nil for pid \(pid) (bundle \(bundleDescription))")
            return CaptureResult(windows: [], needsRetry: needsRetry)
        }

        var captured: [ManagedWindow] = []
        let elements = windowElements(from: windowsObject)
        let tally = CaptureTally()
        for element in elements {
            if let managed = captureWindowIfNeeded(
                element: element,
                pid: pid,
                appElement: appElement,
                allowReturningExisting: allowExisting,
                notifyDelegate: notifyDelegate,
                needsRetry: &needsRetry,
                tally: tally
            ) {
                captured.append(managed)
            }
        }
        Logger.debug(
            "captureWindows: pid \(pid) (\(bundleIdentifier ?? "unknown-bundle-identifier")): \(elements.count) window element(s), " +
                "\(tally.alreadyTracked) already tracked, \(captured.count) returned (allowExisting: \(allowExisting))"
        )

        return CaptureResult(
            windows: captured,
            needsRetry: needsRetry || accessibilityWatcher.hasPendingWindowRegistrations(for: pid)
        )
    }

    internal func captureWindowIfNeeded(
        element: AXUIElement,
        pid: pid_t,
        appElement: AXUIElement,
        allowReturningExisting: Bool,
        notifyDelegate: Bool,
        needsRetry: UnsafeMutablePointer<Bool>? = nil,
        tally: CaptureTally? = nil
    ) -> ManagedWindow? {
        let cgResult = cgWindowIdWithStatus(for: element, pid: pid, context: "captureWindowIfNeeded")
        guard let cgWindowId = cgResult.id else {
            // An application that did not answer may answer later; any other error (an element
            // that is not a window, say) is the same on every retry.
            if cgResult.axError == .cannotComplete {
                needsRetry?.pointee = true
            } else if cgResult.axError == nil {
                // Received CGWindowID 0; the window may not be fully initialized yet.
                needsRetry?.pointee = true
            }

            Logger.debug("captureWindowIfNeeded: Skipping window because CGWindowID is unavailable for pid \(pid)")
            return nil
        }

        let windowNumStr = String(cgWindowId)
        let identifier = ExternalWindowIdentifier(pid: pid, cgWindowId: Int(cgWindowId))

        // The management criteria decide only whether Zonogy starts tracking a window, so a
        // tracked window is not checked against them again.
        let existing = managedWindow(matching: element, identifier: identifier)
        let isMinimized: Bool
        if let existing {
            tally?.alreadyTracked += 1
            // Only the native-tab check below uses a tracked window's minimized state, and it
            // skips placed windows.
            isMinimized = !existing.isPlacedInZone && ManagedWindow.isMinimizedPerAccessibility(element)
        } else {
            // Every capture passes here, so an ignored application's window never enters, even
            // through a notification queued before the application became ignored.
            if let application = NSRunningApplication(processIdentifier: pid), applicationExceptionPolicy.ignores(application) {
                Logger.debug("captureWindowIfNeeded: Skipping CGWindowID \(windowNumStr) of ignored pid \(pid)")
                return nil
            }
            switch checkManagementCriteria(element, pid: pid, cgWindowId: cgWindowId) {
            case .met(let minimized):
                isMinimized = minimized
            case .unmet:
                return nil
            case .unanswered:
                needsRetry?.pointee = true
                return nil
            }
        }

        if let existing,
           existing.externalIdentifier == identifier,
           AccessibilityElementKey(element: existing.backing.element) != AccessibilityElementKey(element: element) {
            rebindElement(for: existing, newElement: element, appElement: appElement)
        }

        let shouldEvaluateNativeTabReplacement = NativeTabReplacementPolicy.shouldEvaluateIncomingWindow(
            isPlacedInZone: existing?.isPlacedInZone ?? false,
            isMinimized: isMinimized,
            nativeTabHandlingDisabled: nativeTabHandlingDisabled
        )

        if let existing,
           existing.isPlacedInZone,
           isExternallyMovingRecently(windowId: existing.windowId),
           let collapsed = collapsePlacedNativeTabSourceIfNeeded(
               existing,
               appElement: appElement,
               reason: "recent-app-driven-move-capture"
           ) {
            return collapsed
        }

        if let existing, !shouldEvaluateNativeTabReplacement {
            // Within an enumeration pass the tally's summary line stands in for this one.
            if tally == nil {
                Logger.debug(
                    "captureWindowIfNeeded: Window already exists for pid \(pid) as managed \(existing.windowId) (CGWindowID: \(windowNumStr)), allowReturningExisting=\(allowReturningExisting)"
                )
            }
            return allowReturningExisting ? existing : nil
        }

        if existing == nil,
           let restored = restorePendingPrunedWindowIfNeeded(
            identifier: identifier,
            element: element,
            appElement: appElement,
            notifyDelegate: notifyDelegate,
            isMinimized: isMinimized
        ) {
            Logger.debug("captureWindowIfNeeded: Restored deferred-prune window \(restored.windowId) for pid \(pid)")
            return restored
        }

        var openingFrame: CGRect?
        if shouldEvaluateNativeTabReplacement {
            guard let frame = WindowServerWindowList.frame(
                for: identifier.cgWindowId,
                ownerPid: identifier.pid
            ) else {
                needsRetry?.pointee = true
                Logger.debug(
                    "captureWindowIfNeeded: Waiting for live WindowServer frame before managing pid \(pid), CGWindowID \(identifier.cgWindowId) (native tab handling enabled)"
                )
                return nil
            }
            Logger.debug(
                "Native tab replacement: incoming live WindowServer frame available for pid \(pid), CGWindowID \(identifier.cgWindowId): \(frame)"
            )
            if let replacement = replaceNativeTabBackingIfNeeded(
                element: element,
                identifier: identifier,
                appElement: appElement,
                incomingFrame: frame
            ) {
                return replacement
            }
            openingFrame = frame
        }

        if let existing {
            Logger.debug(
                "Native tab replacement: no placed coincident window found for unplaced existing managed window \(existing.windowId) (pid \(pid), CGWindowID \(identifier.cgWindowId)); allowReturningExisting=\(allowReturningExisting)"
            )
            if notifyDelegate, existing.awaitsUnminimizePlacement {
                existing.awaitsUnminimizePlacement = false
                Logger.debug("captureWindowIfNeeded: placing window \(existing.windowId), whose unminimize waited for this native-tab check")
                delegate?.windowDidDeminiaturize(windowId: existing.windowId)
            }
            return allowReturningExisting ? existing : nil
        }

        if pendingPrunedWindows.hasEntries(forPid: pid) {
            clearPendingPrunedWindowsForNewManagedWindow(pid: pid, discoveredIdentifier: identifier)
        }

        let elementKey = AccessibilityElementKey(element: element)
        let windowId = windowRegistry.allocateIdentifier()
        let managed = ManagedWindow(
            windowId: windowId,
            backing: ManagedWindowBacking(element: element, pid: pid, cgWindowId: identifier.cgWindowId)
        )
        // Seed the cached frame now so it is available even if placement issues no move
        // (e.g. the window is already at its target frame); refreshed on later move/resize.
        // A window found minimized gets no minimize notification, so seed its pre-minimize frame too.
        recordCachedFrame(for: managed)
        if let frame = openingFrame ?? managed.cachedFrame {
            managed.backing.frameRestoreWatch = isMinimized
                ? .minimized(frame: frame)
                : .watching(original: frame, after: .capture, since: Date())
        }
        windowRegistry.insert(managed)
        externalWindowsByElement[elementKey] = managed
        externalWindows[identifier] = managed

        if isMinimized {
            Logger.debug("Captured minimized window \(identifier.cgWindowId) from pid \(pid) as managed id \(managed.windowId) (tracking only, no zone placement)")
        } else {
            Logger.debug("Captured external window \(identifier.cgWindowId) from pid \(pid) as managed id \(managed.windowId)")
        }

        registerAccessibilityNotifications(for: managed, appElement: appElement)

        // Minimized windows are tracked but not placed in zones.
        if notifyDelegate && isMinimized {
            delegate?.windowController(self, didCaptureMinimizedWindow: managed)
        } else if notifyDelegate {
            Logger.debug("captureWindowIfNeeded: Notifying delegate about captured window \(managed.windowId) for pid \(pid)")
            delegate?.windowController(self, didCaptureExternalWindow: managed)
        }

        Logger.debug("captureWindowIfNeeded: Successfully captured window \(managed.windowId) for pid \(pid)")
        return managed
    }

    /// Extract an `[AXUIElement]` from the value of a `kAXWindowsAttribute` query.
    internal func windowElements(from windowsObject: CFTypeRef) -> [AXUIElement] {
        AXCall.elementArray(from: windowsObject) ?? []
    }

    /// Refresh `managed.cachedFrame` from the live accessibility frame, telling the delegate when it
    /// changed. Invoked on the AXMoved/AXResized notifications we already observe, so the cache
    /// tracks the window's real on-screen frame (including ActiveFit reveal and manual resizes).
    @discardableResult
    internal func recordCachedFrame(for managed: ManagedWindow) -> CGRect? {
        // Returns the frame just read (nil when unreadable) so callers can reuse it instead of
        // reading it again; only a usable frame replaces the cached one.
        let frame = actualFrameInAccessibilityCoordinates(for: managed)
        guard let frame, frame.width > 0, frame.height > 0 else {
            Logger.debug("recordCachedFrame: no usable accessibility frame for window \(managed.windowId) (pid \(managed.backing.pid), CGWindowID \(managed.backing.cgWindowId)); keeping previous cached frame")
            return frame
        }
        guard managed.cachedFrame != frame else {
            return frame
        }
        managed.cachedFrame = frame
        delegate?.windowCachedFrameDidChange(windowId: managed.windowId)
        return frame
    }

    /// Enumerate the application's current windows and look for a *fresh* AX element whose
    /// CGWindowID matches `cgWindowId`, skipping `excludedElement` (typically a just-destroyed
    /// element that may still linger in the enumeration). A successful complete enumeration
    /// that lacks the identifier is kept distinct from an unavailable or partial AX result.
    internal func liveWindowElement(
        forPid pid: pid_t,
        cgWindowId: Int,
        excluding excludedElement: AXUIElement,
        appElement: AXUIElement
    ) -> LiveWindowElementLookup {
        var windowsObject: CFTypeRef?
        let status = AXCall.copyAttribute(appElement, kAXWindowsAttribute as CFString, &windowsObject)
        guard status == .success, let windowsObject else {
            return .unavailable
        }

        let isWindowArray = windowsObject is [AXUIElement]
            || CFGetTypeID(windowsObject) == CFArrayGetTypeID()
        guard isWindowArray else {
            return .unavailable
        }

        let excludedKey = AccessibilityElementKey(element: excludedElement)
        var encounteredUnresolvedElement = false
        for element in windowElements(from: windowsObject) {
            guard AccessibilityElementKey(element: element) != excludedKey else {
                continue
            }
            let result = cgWindowIdWithStatus(for: element, pid: pid, context: "window-liveness-rebind")
            guard let resolved = result.id else {
                encounteredUnresolvedElement = true
                continue
            }
            if Int(resolved) == cgWindowId {
                return .found(element)
            }
        }

        return encounteredUnresolvedElement ? .unavailable : .absent
    }
}

/// Outcome counts for one enumeration pass over an application's windows, so `captureWindows`
/// logs a single summary line instead of one "already tracked" line per window.
final class CaptureTally {
    var alreadyTracked = 0
}
