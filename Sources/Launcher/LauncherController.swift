/// Coordinates the Launcher UI, key monitoring, and window/app selection

import AppKit
import SwiftUI

protocol LauncherControllerDelegate: AnyObject {
    /// Called when a window is selected from the window list
    func launcherController(_ controller: LauncherController, didSelectWindow window: LauncherWindowItem)

    /// Called when an application should be launched
    func launcherController(_ controller: LauncherController, didLaunchApp url: URL)

    /// Called when a file or folder row is selected: it should open in its default app.
    func launcherController(_ controller: LauncherController, didOpenFileOrFolder url: URL)

    /// Called when the user selects an application row while Option is held: instead of the
    /// default launcher action, Zonogy should open a new window of that app in the targeted zone.
    func launcherController(_ controller: LauncherController, didRequestNewWindowForApp url: URL)

    /// Called when an app header is selected (activate app without targeting a window)
    func launcherController(_ controller: LauncherController, didActivateApp bundleIdentifier: String)

    /// Starts a Launcher row drag session and returns the effective payload that should stay attached to it.
    func launcherController(_ controller: LauncherController, beginDrag payload: LauncherDragPayload) -> LauncherDragPayload?

    /// Called when the Launcher UI hides at the start of a row drag. The session lives on
    /// until the drag ends (`launcherControllerDidDismiss` fires then), but the window is
    /// already gone, so visibility-tied UI should update now.
    func launcherControllerDidHideForDrag(_ controller: LauncherController)

    /// Called repeatedly during a Launcher row drag session as the cursor moves.
    func launcherControllerDidUpdateDrag(_ controller: LauncherController, cursorPointAX: CGPoint?)

    /// Called when a Launcher row drag session ends. Returns true if the drop resolved successfully.
    func launcherController(_ controller: LauncherController, didEndDrag payload: LauncherDragPayload, cursorPointAX: CGPoint?) -> Bool

    /// Called when the user cancels an in-flight Launcher row drag (e.g., by pressing Escape).
    /// The delegate should tear down any cursor-driven drag session it owns.
    func launcherControllerDidCancelDrag(_ controller: LauncherController)

    /// Called when the launcher is explicitly cancelled.
    func launcherControllerDidCancel(_ controller: LauncherController)

    /// Called when the launcher is dismissed
    func launcherControllerDidDismiss(_ controller: LauncherController)

    /// Returns the frame of the targeted zone in screen coordinates, and its screen descriptor
    func targetedZoneFrame() -> (CGRect, ScreenDescriptor)?

    /// Returns the screen ID for the targeted zone (for fallback centering)
    func targetedScreenId() -> CGDirectDisplayID?

    /// Provides window information for the launcher
    var launcherWindowProvider: LauncherWindowProvider { get }

    /// Returns the PID of the application that owns the menu bar (frontmost non-Zonogy app)
    func menuBarOwnerPid() -> pid_t?

    /// Returns the current cursor point in accessibility coordinates.
    func launcherCurrentCursorAccessibilityPoint() -> CGPoint?

    /// Called when the user presses a zone-removal shortcut (Cmd-M or Cmd-W) while the Launcher is open
    func launcherControllerDidRequestRemoveZone(_ controller: LauncherController)

    /// Called once the Launcher has been shown or moved to a new target, so the delegate can
    /// record what now lies beneath it (see `yieldToUnmanagedWindows`).
    func launcherControllerDidPlace(_ controller: LauncherController)
}

final class LauncherController {
    private enum CloseReason {
        case cancelled
        case dismissed
    }

    weak var delegate: LauncherControllerDelegate?

    private static let forwardedShortcutEventMarker: Int64 = 0x5A4E4759

    private var window: LauncherWindow?
    private var model: LauncherModel?
    private var hostingView: NSHostingView<LauncherView>?
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var flagsGlobalMonitor: Any?
    private var flagsLocalMonitor: Any?
    private var clickMonitor: ClickOutsideMonitor?
    private var appQuitObservation: NSKeyValueObservation?
    /// The unmanaged windows the open Launcher was last found over, and where (see
    /// `yieldToUnmanagedWindows`). Nil until the first pass-through refresh after opening.
    private var placement: LauncherCoveredWindowPolicy.Placement?
    private var autoShowGraceUntil: Date?
    private var pendingAutoShowGraceOnOpen = false
    /// The frontmost application when the panel last became key (see `windowDidResignKey`).
    private var frontmostAppWhileKey: NSRunningApplication?
    private var clickSuppressionGate = LauncherClickSuppressionGate()
    private lazy var rowDragController = CursorDrivenRowDragController<LauncherDragPayload>(
        logPrefix: "Launcher",
        currentCursorAXProvider: { [weak self] in
            self?.delegate?.launcherCurrentCursorAccessibilityPoint()
        },
        onDidBeginDrag: { _ in },
        onDidUpdateDrag: { [weak self] cursorPointAX in
            guard let self else { return }
            self.delegate?.launcherControllerDidUpdateDrag(self, cursorPointAX: cursorPointAX)
        },
        onDidEndDrag: { [weak self] payload, cursorPointAX in
            guard let self else { return }
            let didResolveDrop = self.delegate?.launcherController(self, didEndDrag: payload, cursorPointAX: cursorPointAX) ?? false
            self.completeRowDrag(didResolveDrop: didResolveDrop)
        },
        onDidCancelByUser: { [weak self] _ in
            guard let self else { return }
            self.delegate?.launcherControllerDidCancelDrag(self)
            self.completeRowDrag(didResolveDrop: false)
        }
    )

    private(set) var isActive = false

    /// Grace period duration for auto-show (prevents immediate dismissal from macOS auto-focus)
    private static let autoShowGracePeriod: TimeInterval = 0.5

    /// Show the Launcher with a grace period that prevents immediate dismissal from focus changes.
    /// Use this when auto-showing (e.g., zone became empty) to handle macOS auto-focus behavior.
    func autoShow() {
        // Start the grace timer only after the panel is actually shown.
        pendingAutoShowGraceOnOpen = true
        show()
    }

    /// Returns true if the Launcher is within its auto-show grace period.
    /// During this period, focus shifting to another window should not dismiss it.
    var isInAutoShowGracePeriod: Bool {
        guard let graceUntil = autoShowGraceUntil else { return false }
        return Date() < graceUntil
    }

    func armInheritedClickSuppression(at screenPoint: CGPoint = NSEvent.mouseLocation) {
        clickSuppressionGate.arm(at: screenPoint)
        Logger.debug("Launcher: Armed inherited click suppression at \(screenPoint)")
    }

    func show() {
        let shouldStartAutoShowGrace = pendingAutoShowGraceOnOpen
        pendingAutoShowGraceOnOpen = false

        guard let delegate = delegate else {
            Logger.debug("Launcher: Cannot show - no delegate")
            return
        }

        // Create model with Zonogy integration (must be on main actor)
        MainActor.assumeIsolated {
            let model = LauncherModel()
            model.windowProvider = delegate.launcherWindowProvider
            self.model = model

            // Positioning creates the window on first use.
            positionWindowOnCurrentTarget()

            // Create the SwiftUI view
            let launcherView = LauncherView(
                model: model,
                onDismiss: { [weak self] in self?.cancel() },
                onLaunchApp: { [weak self] url in self?.handleAppLaunch(url: url) },
                onSelectWindow: { [weak self] window in self?.handleWindowSelection(window: window) },
                onActivateApp: { [weak self] bundleId in self?.handleAppActivation(bundleId: bundleId) },
                onBeginDrag: { [weak self] payload in self?.beginDrag(payload: payload) }
            )

            let hostingView = NSHostingView(rootView: launcherView)
            hostingView.translatesAutoresizingMaskIntoConstraints = false
            self.hostingView = hostingView

            // Add hosting view to the visual effect view
            if let visualEffectView = window?.visualEffectView {
                visualEffectView.subviews.forEach { $0.removeFromSuperview() }
                visualEffectView.addSubview(hostingView)
                NSLayoutConstraint.activate([
                    hostingView.leadingAnchor.constraint(equalTo: visualEffectView.leadingAnchor),
                    hostingView.trailingAnchor.constraint(equalTo: visualEffectView.trailingAnchor),
                    hostingView.topAnchor.constraint(equalTo: visualEffectView.topAnchor),
                    hostingView.bottomAnchor.constraint(equalTo: visualEffectView.bottomAnchor),
                ])
            }

            window?.makeKeyAndOrderFront(nil)

            if shouldStartAutoShowGrace {
                self.autoShowGraceUntil = Date().addingTimeInterval(Self.autoShowGracePeriod)
            } else {
                self.autoShowGraceUntil = nil
            }
        }

        startKeyMonitor()
        startMouseMonitor()
        startFlagsMonitor()
        startClickMonitor()
        startAppQuitObserver()

        isActive = true
        Logger.debug("Launcher: Opened")
        delegate.launcherControllerDidPlace(self)
    }

    func hide() {
        completeClose(reason: .dismissed)
    }

    func cancel() {
        completeClose(reason: .cancelled)
    }

    private func completeClose(reason: CloseReason) {
        guard isActive else {
            return
        }

        tearDownVisibleLauncherUI()
        Logger.debug("Launcher: Closed")

        if reason == .cancelled {
            delegate?.launcherControllerDidCancel(self)
        }
        delegate?.launcherControllerDidDismiss(self)
    }

    private func tearDownVisibleLauncherUI() {
        stopKeyMonitor()
        stopMouseMonitor()
        stopFlagsMonitor()
        stopClickMonitor()
        stopAppQuitObserver()

        window?.orderOut(nil)
        hostingView = nil
        model = nil
        placement = nil
        pendingAutoShowGraceOnOpen = false
        autoShowGraceUntil = nil
        clickSuppressionGate.clear()

        isActive = false
    }

    private func beginDrag(payload: LauncherDragPayload) {
        guard isActive,
              let delegate,
              let resolvedPayload = delegate.launcherController(self, beginDrag: payload) else {
            return
        }

        tearDownVisibleLauncherUI()
        Logger.debug("Launcher: Closed for drag")
        delegate.launcherControllerDidHideForDrag(self)

        // For an application-row drag (either window-mode or launch-target-mode), Option toggles
        // the preview into a "new window" affordance. For a managedWindow drag (an existing
        // window from the window list), we don't toggle since dragging a specific window has a
        // clear single meaning.
        let normalTitle = resolvedPayload.previewTitle
        let alternateTitle = optionAlternateTitle(for: resolvedPayload, originalPayload: payload)
        let affordance = alternateTitle.map { NewWindowAffordance(normalTitle: normalTitle, alternateTitle: $0) }

        rowDragController.beginDrag(
            for: resolvedPayload,
            title: normalTitle,
            initialCursorPointCocoa: NSEvent.mouseLocation,
            driveViaMouseMonitors: true,
            newWindowAffordance: affordance
        )
    }

    /// Returns the alternate (Option-held) preview title for a drag, or nil if Option should
    /// not toggle anything for this payload.
    private func optionAlternateTitle(
        for resolvedPayload: LauncherDragPayload,
        originalPayload: LauncherDragPayload
    ) -> String? {
        // Application rows: alternate title is the app's display name.
        if case .application(let item) = originalPayload {
            return item.displayName
        }
        // managedWindow rows in the window list don't get an Option affordance; the user is
        // explicitly dragging that window. Dragging .launchableItem also doesn't get one.
        _ = resolvedPayload
        return nil
    }

    private func completeRowDrag(didResolveDrop: Bool) {
        if didResolveDrop {
            Logger.debug("Launcher: Drag completed")
            delegate?.launcherControllerDidDismiss(self)
            return
        }

        Logger.debug("Launcher: Drag cancelled")
        delegate?.launcherControllerDidCancel(self)
        delegate?.launcherControllerDidDismiss(self)
    }

    func repositionToCurrentTarget() {
        guard isActive else {
            return
        }
        positionWindowOnCurrentTarget()
        refreshKeyWindowIfActive()
        delegate?.launcherControllerDidPlace(self)
    }

    /// Called by each pass-through refresh with the unmanaged windows now beneath the open
    /// Launcher: dismisses it when one arrived since it was last found here. The first reading
    /// after opening, and the first after any move, instead records what it was placed over;
    /// `launcherControllerDidPlace` has the delegate refresh promptly in both cases, while a
    /// sync-driven move (`repositionIfNeeded`) relies on the sync's own refresh.
    func yieldToUnmanagedWindows(_ windowNumbers: Set<Int>) {
        guard isActive, let window else {
            return
        }
        switch LauncherCoveredWindowPolicy.yieldDecision(
            placement: placement,
            launcherFrame: window.frame,
            coveredWindowNumbers: windowNumbers
        ) {
        case .keep(let placement):
            self.placement = placement
        case .yield:
            Logger.debug("Launcher: Dismissed because an unmanaged window appeared beneath it")
            hide()
        }
    }

    /// Moves the window to where the current target puts it, creating it on first use. Moving
    /// it while hidden is harmless, so this also serves `frameForCurrentTarget()`.
    private func positionWindowOnCurrentTarget() {
        if window == nil {
            let newWindow = LauncherWindow()
            newWindow.onDidBecomeKey = { [weak self] in self?.windowDidBecomeKey() }
            newWindow.onDidResignKey = { [weak self] in self?.windowDidResignKey() }
            window = newWindow
        }
        guard let delegate, let window else {
            return
        }
        if let (zoneFrame, descriptor) = delegate.targetedZoneFrame() {
            window.centerOnZone(frame: zoneFrame, screenDescriptor: descriptor)
        } else if let screenId = delegate.targetedScreenId() {
            // No zone frame means floating zone is targeted - position lower on screen
            window.centerOnScreen(screenId, forFloatingZone: true)
        } else if NSScreen.main != nil {
            // Fall back to main screen
            window.center()
        }
    }

    /// Where the Launcher would appear for the current target, in Cocoa screen coordinates:
    /// positions the (hidden) window there and reports its frame.
    func frameForCurrentTarget() -> CGRect {
        positionWindowOnCurrentTarget()
        return window?.frame ?? .zero
    }

    /// The open Launcher's frame in Cocoa screen coordinates, or nil while it is not showing.
    var visibleFrame: CGRect? {
        isActive ? window?.frame : nil
    }

    /// Refreshes Launcher keyboard focus during ordinary UI repositioning without activating Zonogy.
    private func refreshKeyWindowIfActive() {
        guard isActive, let window else { return }
        window.makeKeyAndOrderFront(nil)
    }

    private func windowDidBecomeKey() {
        frontmostAppWhileKey = NSWorkspace.shared.frontmostApplication
        refocusSearchField()
    }

    /// Another application's panel took the keyboard without becoming frontmost (Siri, LaunchBar): the
    /// Launcher can no longer be typed into and no focus change would close it, so it is cancelled like
    /// an outside click. Decided a turn later, once key status settles, so that another Zonogy panel
    /// opening over the Launcher (the WinShot chooser) keeps it. Application switches are left to the
    /// delegate's focus rules, except the one macOS makes when the frontmost application quits (after a
    /// forwarded Cmd-Q, for one): the Launcher stays and takes the keyboard back. The quit observer
    /// does that as the application quits, but AppKit can report the loss only after the quit.
    private func windowDidResignKey() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isActive, NSApp.keyWindow == nil,
                  !self.reclaimKeyboardAfterFrontmostQuit() else {
                return
            }
            if NSWorkspace.shared.frontmostApplication?.processIdentifier
                == self.frontmostAppWhileKey?.processIdentifier {
                Logger.debug("Launcher: Cancelling because another application took keyboard focus")
                self.cancel()
            }
        }
    }

    /// Takes the keyboard back once the application that was frontmost while the Launcher was key has
    /// quit and no Zonogy window has the keyboard (the WinShot chooser can be open over the Launcher).
    /// The quit is judged by the application leaving `runningApplications`, which `isTerminated` lags (it
    /// still reads false while that removal is reported). Returns whether it did.
    @discardableResult
    private func reclaimKeyboardAfterFrontmostQuit() -> Bool {
        guard isActive, NSApp.keyWindow == nil, let app = frontmostAppWhileKey,
              !NSWorkspace.shared.runningApplications.contains(app) else {
            return false
        }
        Logger.debug("Launcher: Taking keyboard focus back after the frontmost application quit")
        makeKeyIfActive()
        return true
    }

    /// Re-focuses the search field whenever the panel becomes key (`LauncherWindow.onDidBecomeKey`).
    /// SwiftUI ends the field's editing when the panel resigns key, as when the WinShot chooser opens
    /// over the Launcher, and does not resume it when the panel becomes key again (AppKit hands key
    /// status back once the chooser closes), which would leave the Launcher visible but deaf to typing.
    private func refocusSearchField() {
        guard isActive else { return }
        MainActor.assumeIsolated {
            self.model?.requestSearchFieldFocus()
        }
    }

    /// Takes keyboard focus back for the open Launcher after a system event took it (another app
    /// quitting, sleep), the way opening the Launcher takes it, without activating Zonogy: while Zonogy
    /// is the active app, another app's panel taking the keyboard (Siri) does not resign the Launcher's
    /// key status, so `windowDidResignKey` could not dismiss it, and closing the Launcher would leave
    /// typing with Zonogy.
    func makeKeyIfActive() {
        guard isActive, let window else { return }
        window.makeKeyAndOrderFront(nil)
        // Explicit here: after wake the panel may still count as key, so becoming key would not
        // re-focus the field, and this recovery runs only once per wake.
        refocusSearchField()
        Logger.debug("Launcher: Made key after system event - isNowKey:\(window.isKeyWindow)")
    }

    /// Re-anchors the open Launcher when its target or that target's frame moved; positioning
    /// is idempotent, so the keyboard-focus refresh is gated on the window actually having moved.
    func repositionIfNeeded() {
        guard isActive, let window else {
            return
        }
        let previousFrame = window.frame
        positionWindowOnCurrentTarget()
        guard window.frame != previousFrame else {
            return
        }
        refreshKeyWindowIfActive()
    }

    /// Re-derives zone-dependent data (per-app "default window in zone" status, per-app
    /// window counts, and per-window placed-in-zone glyphs) from the current window/zone
    /// state. Called after any zone sync so the visible Launcher row glyphs and badges
    /// stay consistent with the optimistic auto-show path, where the Launcher is shown
    /// before the AX miniaturize/deminiaturize notifications update zone bookkeeping.
    func refreshZoneDerivedDataIfActive() {
        guard isActive else { return }
        MainActor.assumeIsolated {
            self.model?.refreshDefaultWindowZoneStatus()
            self.model?.refreshWindowItemPlacementStates()
        }
    }

    // MARK: - Event Handling

    private func handleAppLaunch(url: URL) {
        // Capture state synchronously, before `hide()` tears down the model. Option-new-window
        // only applies to application rows; file/folder rows always just open.
        let isOptionHeld = NSEvent.modifierFlags.contains(.option)
        let isAppItem = MainActor.assumeIsolated { model?.selectedItem()?.kind == .application }
        hide()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if !isAppItem {
                self.delegate?.launcherController(self, didOpenFileOrFolder: url)
            } else if isOptionHeld {
                self.delegate?.launcherController(self, didRequestNewWindowForApp: url)
            } else {
                self.delegate?.launcherController(self, didLaunchApp: url)
            }
        }
    }

    private func handleWindowSelection(window: LauncherWindowItem) {
        hide()
        // Dispatch async to let the UI hide before doing work
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.launcherController(self, didSelectWindow: window)
        }
    }

    private func handleAppActivation(bundleId: String) {
        hide()
        // Dispatch async to let the UI hide before doing work
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.delegate?.launcherController(self, didActivateApp: bundleId)
        }
    }

    // MARK: - Key Monitoring

    private func startKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Only while the Launcher holds keyboard focus: local monitors see every key event Zonogy
            // receives, in installation order, so without this the Launcher would take Escape (and the
            // arrows) away from a Zonogy panel that opened over it, such as the WinShot chooser.
            guard let self, self.isActive, self.window?.isKeyWindow == true else { return event }
            return self.handleKeyDown(event) ? nil : event
        }
    }

    private func stopKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private func startMouseMonitor() {
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseUp, .mouseMoved, .leftMouseDragged]
        ) { [weak self] event in
            guard let self = self else { return event }
            return self.handleMouseEvent(event) ? nil : event
        }
    }

    private func stopMouseMonitor() {
        if let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
        }
    }

    // MARK: - Modifier Monitoring

    private func startFlagsMonitor() {
        // Seed the model with the current Option state in case Option is already held when the
        // Launcher opens, then observe changes via global + local monitors. Global covers the
        // case where another app is frontmost; local covers events delivered to Zonogy.
        updateOptionHeldInModel(NSEvent.modifierFlags.contains(.option))

        if flagsGlobalMonitor == nil {
            flagsGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
                self?.handleFlagsChanged(event)
            }
        }
        if flagsLocalMonitor == nil {
            flagsLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { [weak self] event in
                self?.handleFlagsChanged(event)
                return event
            }
        }
    }

    private func stopFlagsMonitor() {
        if let monitor = flagsGlobalMonitor {
            NSEvent.removeMonitor(monitor)
            flagsGlobalMonitor = nil
        }
        if let monitor = flagsLocalMonitor {
            NSEvent.removeMonitor(monitor)
            flagsLocalMonitor = nil
        }
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        updateOptionHeldInModel(event.modifierFlags.contains(.option))
    }

    private func updateOptionHeldInModel(_ isOption: Bool) {
        MainActor.assumeIsolated {
            guard let model = self.model, model.isOptionHeld != isOption else { return }
            model.isOptionHeld = isOption
        }
    }

    private func handleMouseEvent(_ event: NSEvent) -> Bool {
        guard clickSuppressionGate.isArmed else {
            return false
        }

        let screenPoint = screenPoint(for: event)
        switch event.type {
        case .mouseMoved, .leftMouseDragged:
            clickSuppressionGate.notePointerLocation(screenPoint)
            return false
        case .leftMouseDown, .leftMouseUp:
            let targetsLauncher = event.window === window || window?.frame.contains(screenPoint) == true
            if clickSuppressionGate.shouldSuppressLauncherPointerEvent(
                at: screenPoint,
                targetsLauncher: targetsLauncher
            ) {
                Logger.debug(
                    "Launcher: Suppressed inherited click-through type=\(event.type.rawValue) clickCount=\(event.clickCount)"
                )
                return true
            }
            return false
        default:
            return false
        }
    }

    private func screenPoint(for event: NSEvent) -> CGPoint {
        if let eventWindow = event.window {
            return eventWindow.convertPoint(toScreen: event.locationInWindow)
        }
        return NSEvent.mouseLocation
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        return MainActor.assumeIsolated {
            // Ignore our own synthetic forwarded shortcut events if they bounce back to Zonogy.
            if isForwardedShortcutEcho(event) {
                Logger.debug("Launcher: Ignored forwarded shortcut echo keyCode=\(event.keyCode)")
                return true
            }

            guard let model = model else { return false }

            switch event.keyCode {
            case 53:  // Escape
                switch model.mode {
                case .appList:
                    cancel()
                case .windowList:
                    model.exitWindowMode()
                }
                return true

            case 126:  // Up arrow
                switch model.mode {
                case .appList:
                    model.moveSelection(by: -1)
                case .windowList:
                    model.moveWindowSelection(by: -1)
                }
                return true

            case 125:  // Down arrow
                switch model.mode {
                case .appList:
                    model.moveSelection(by: 1)
                case .windowList:
                    model.moveWindowSelection(by: 1)
                }
                return true

            case 36:  // Return/Enter
                // Let Command/Control-modified Return fall through to global shortcuts (e.g. "Move
                // Focused Window to Destination", Control-Command-Return by default) instead of
                // being consumed as a list selection. Plain Return still selects; Option-Return
                // still opens a new window.
                if !event.modifierFlags.intersection([.command, .control]).isEmpty {
                    return false
                }
                switch model.mode {
                case .appList:
                    if let url = model.recordAndGetSelectedItem() {
                        handleAppLaunch(url: url)
                    }
                case .windowList:
                    if model.isAppHeaderSelected {
                        if let bundleId = model.windowModeBundleIdentifier() {
                            handleAppActivation(bundleId: bundleId)
                        }
                    } else if let windowItem = model.selectedWindowItem() {
                        handleWindowSelection(window: windowItem)
                    }
                }
                return true

            case 48:  // Tab
                let shiftPressed = event.modifierFlags.contains(.shift)
                if shiftPressed {
                    // Shift-Tab: exit window mode if in it
                    if case .windowList = model.mode {
                        model.exitWindowMode()
                        return true
                    }
                } else {
                    // Tab: enter window mode if app has multiple windows
                    if case .appList = model.mode {
                        model.enterWindowMode()
                        return true
                    }
                }
                return false

            case 124:  // Right arrow
                // Right arrow at end of search string = Tab (drill into window list)
                if case .appList = model.mode, isCaretAtEndOfSearchField() {
                    model.enterWindowMode()
                    return true
                }
                return false

            case 123:  // Left arrow
                // Left arrow at start of search string = Escape (exit window list)
                if case .windowList = model.mode, isCaretAtStartOfSearchField() {
                    model.exitWindowMode()
                    return true
                }
                return false

            case 13:  // W key
                // Cmd-W removes the targeted zone (same as Cmd-M)
                if event.modifierFlags.contains(.command) {
                    delegate?.launcherControllerDidRequestRemoveZone(self)
                    return true
                }
                return false

            case 0:  // A key
                // Cmd-A selects the whole search string (Zonogy has no Edit menu to supply Select All).
                guard event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                      let fieldEditor = window?.firstResponder as? NSTextView else {
                    return false
                }
                fieldEditor.selectAll(nil)
                return true

            default:
                // Forward specific shortcuts to the menu bar owner app
                if forwardShortcutIfNeeded(event) {
                    return true
                }
                return false
            }
        }
    }

    // MARK: - Cursor Position Detection

    /// Returns true if the text cursor is at the end of the search field (or the field is empty).
    @MainActor
    private func isCaretAtEndOfSearchField() -> Bool {
        guard let model = model else { return true }

        // Try to get the field editor from the window.
        // The first responder during text editing is the shared field editor (NSTextView).
        if let window = window,
           let textView = window.firstResponder as? NSTextView {
            let selectedRange = textView.selectedRange()
            let textLength = textView.string.count
            // Caret is at end if selection starts at (or beyond) text length and nothing is selected
            return selectedRange.location >= textLength && selectedRange.length == 0
        }

        // Fallback: if query is empty, right arrow should drill down
        return model.query.isEmpty
    }

    /// Returns true if the text cursor is at the start of the search field (or the field is empty).
    @MainActor
    private func isCaretAtStartOfSearchField() -> Bool {
        guard let model = model else { return true }

        // Try to get the field editor from the window.
        if let window = window,
           let textView = window.firstResponder as? NSTextView {
            let selectedRange = textView.selectedRange()
            // Caret is at start if selection starts at position 0 and nothing is selected
            return selectedRange.location == 0 && selectedRange.length == 0
        }

        // Fallback: if query is empty, left arrow should exit window mode
        return model.query.isEmpty
    }

    // MARK: - Shortcut Forwarding

    /// Handles specific Launcher shortcuts by forwarding to the menu bar owner app.
    /// Returns true if the event was consumed (forwarded or intentionally dropped), false otherwise.
    private func forwardShortcutIfNeeded(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags
        let keyCode = event.keyCode

        // Check for specific shortcuts to forward.
        // Use lenient modifier matching: require certain modifiers, forbid others,
        // but ignore caps lock, function, numericPad, and help keys.
        let hasCommand = modifiers.contains(.command)
        let hasShift = modifiers.contains(.shift)
        let hasOption = modifiers.contains(.option)
        let hasControl = modifiers.contains(.control)

        let shouldForward: Bool
        let forwardModifiers: CGEventFlags

        switch keyCode {
        case 45:  // N key
            if hasCommand && !hasOption && !hasControl {
                if hasShift {
                    // Cmd-Shift-N
                    shouldForward = true
                    forwardModifiers = [.maskCommand, .maskShift]
                } else {
                    // Cmd-N
                    shouldForward = true
                    forwardModifiers = [.maskCommand]
                }
            } else {
                shouldForward = false
                forwardModifiers = []
            }
        case 12:  // Q key
            if hasCommand && !hasShift && !hasOption && !hasControl {
                // Cmd-Q
                shouldForward = true
                forwardModifiers = [.maskCommand]
            } else {
                shouldForward = false
                forwardModifiers = []
            }
        case 31:  // O key
            if hasCommand && !hasShift && !hasOption && !hasControl {
                // Cmd-O
                shouldForward = true
                forwardModifiers = [.maskCommand]
            } else {
                shouldForward = false
                forwardModifiers = []
            }
        case 13:  // W key (Cmd-W handled above as zone removal)
            shouldForward = false
            forwardModifiers = []
        default:
            shouldForward = false
            forwardModifiers = []
        }

        guard shouldForward else { return false }

        guard let targetPid = delegate?.menuBarOwnerPid() else {
            Logger.debug("Launcher: Consumed shortcut keyCode=\(keyCode) because menu bar owner pid is unavailable")
            return true
        }

        if targetPid == getpid() {
            Logger.debug("Launcher: Consumed shortcut keyCode=\(keyCode) to prevent forwarding loop to Zonogy pid=\(targetPid)")
            return true
        }

        // Create and post CGEvent to the target application
        guard let keyDownEvent = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
              let keyUpEvent = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) else {
            return false
        }

        keyDownEvent.flags = forwardModifiers
        keyUpEvent.flags = forwardModifiers
        keyDownEvent.setIntegerValueField(.eventSourceUserData, value: Self.forwardedShortcutEventMarker)
        keyUpEvent.setIntegerValueField(.eventSourceUserData, value: Self.forwardedShortcutEventMarker)

        keyDownEvent.postToPid(targetPid)
        keyUpEvent.postToPid(targetPid)

        Logger.debug("Launcher: Forwarded shortcut keyCode=\(keyCode) to pid=\(targetPid)")
        return true
    }

    private func isForwardedShortcutEcho(_ event: NSEvent) -> Bool {
        guard let cgEvent = event.cgEvent else {
            return false
        }
        return cgEvent.getIntegerValueField(.eventSourceUserData) == Self.forwardedShortcutEventMarker
    }

    // MARK: - Click Outside Monitoring

    private func startClickMonitor() {
        guard let window = window else { return }
        let monitor = ClickOutsideMonitor(window: window, mode: .globalOnly) { [weak self] in
            guard let self, self.isActive else { return }
            self.cancel()
        }
        monitor.start()
        clickMonitor = monitor
    }

    private func stopClickMonitor() {
        clickMonitor?.stop()
        clickMonitor = nil
    }

    // MARK: - App Quit Observer

    /// Observes app quits to restore Launcher keyboard focus.
    /// When the frontmost app quits (e.g., via forwarded Cmd-Q), macOS activates another app,
    /// which can cause the Launcher's nonactivatingPanel to lose keyboard focus.
    /// This observer ensures we reclaim focus so the user can continue typing. It watches
    /// `runningApplications` because some apps quit without NSWorkspace's termination notification
    /// (see `SystemEventMonitor`). When AppKit registers the loss only after the quit,
    /// `windowDidResignKey` reclaims it instead.
    private func startAppQuitObserver() {
        appQuitObservation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, change in
            guard change.kind == .removal else { return }
            self?.reclaimKeyboardAfterFrontmostQuit()
        }
    }

    private func stopAppQuitObserver() {
        appQuitObservation?.invalidate()
        appQuitObservation = nil
    }
}
