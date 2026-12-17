/// The menu bar's Inspect Frontmost Window command: a panel that follows the frontmost window and
/// says whether Zonogy manages it, with every check Zonogy makes of the window and its application.
/// The panel opens the application's exception in Preferences and, for a window Zonogy doesn't
/// manage, adds the exceptions that would let it, or manages one that passes every check.
import AppKit

extension AppController {
    func inspectFrontmostWindow() {
        // Opening a menu bar menu leaves the frontmost application in front. Nothing asks applications
        // while sleep or the lock screen protects Accessibility (see SPECIFICATION-WAKE.md).
        guard !sleepWakeProtectionActive,
              let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.processIdentifier != getpid() else {
            return
        }
        // Like opening Preferences, this picks up edits to config.json (and adds the bundled defaults
        // it lacks), so the panel follows the file.
        guard reloadConfiguration() else {
            showUnreadableConfig()
            return
        }
        // The panel follows the frontmost application or, while Zonogy is in front (for Preferences,
        // say), the one it showed last, so exception edits show as they take effect.
        var application = frontmost
        WindowInspectorPanel.show { [weak self] in
            // Meanwhile, the panel keeps what it shows.
            guard let self, !sleepWakeProtectionActive else {
                return nil
            }
            if let frontmost = NSWorkspace.shared.frontmostApplication, frontmost.processIdentifier != getpid() {
                application = frontmost
            }
            // (It can quit while Zonogy is in front.)
            guard !application.isTerminated else {
                return WindowInspectorPanel.Content(title: "\(Self.name(of: application)) has quit", icon: application.icon)
            }
            return inspection(of: application)
        }
    }

    /// What the panel says about the frontmost window of `application`.
    private func inspection(of application: NSRunningApplication) -> WindowInspectorPanel.Content {
        let pid = application.processIdentifier
        let name = Self.name(of: application)
        // The bundle identifier Zonogy knows the application by, which Exceptions entries name.
        let bundleIdentifier = configuration.applicationExceptionPolicy.bundleIdentifier(of: application)
        // Offered once an Exceptions entry can name the application.
        var editException: WindowInspectorPanel.Action?
        func content(
            _ title: String,
            _ text: String,
            details: NSAttributedString? = nil,
            outline: CGRect? = nil,
            action: WindowInspectorPanel.Action? = nil
        ) -> WindowInspectorPanel.Content {
            WindowInspectorPanel.Content(
                title: title,
                subtitle: "\(name) (\(bundleIdentifier ?? "no bundle identifier"))",
                text: text,
                details: details,
                icon: application.icon,
                // The WindowServer reports the frame in global coordinates.
                outline: outline.map {
                    CoordinateConversion.accessibilityToCocoa(accessibilityFrame: $0, primaryScreenBounds: primaryScreenBounds)
                },
                leadingAction: editException,
                defaultAction: action
            )
        }
        // An application that doesn't answer may answer later.
        func unreadable(_ status: AXError, _ title: String, _ text: String, outline: CGRect? = nil) -> WindowInspectorPanel.Content {
            if status == .cannotComplete {
                return content("\(name) isn't responding", "Accessibility requests to \(name) time out, so Zonogy can't read its windows.")
            }
            return content(title, "\(text) (AXError \(status.logName), \(status.rawValue))", outline: outline)
        }
        // Access to only some apps (possible from macOS 27.3) could read this window, yet Zonogy manages none then.
        guard AccessibilityPermission.isGranted else {
            return content(
                "Zonogy needs \(AccessibilityPermission.name) permission",
                "Zonogy manages no windows without it. See Preferences > General.")
        }

        let cantManage = "Zonogy can't manage this \(name) window"
        guard let bundleId = bundleIdentifier else {
            let processName = application.executableURL?.lastPathComponent ?? "unknown"
            return content(
                cantManage,
                "Its process, \(processName), has no bundle identifier, so no Exceptions entry can name it. If its executable "
                    + "is inside an app bundle, add \(processName) to deriveBundleIdFromPathForProcesses in config.json so "
                    + "Zonogy reads the identifier from that bundle."
            )
        }
        guard !isXpcOrHelperProcess(application) else {
            return content(cantManage, "\(name) is an XPC service, and Zonogy never manages those.")
        }
        editException = WindowInspectorPanel.Action(title: "Edit Exception…") { [weak self] in
            self?.showPreferences()
            // Placed before the tab changes, which resizes the window from its new place.
            let preferences = PreferencesWindowController.shared
            if let window = preferences.window {
                WindowInspectorPanel.placeBeside(window)
            }
            preferences.editException(appliedTo: bundleId)
        }

        let focused = windowController.focusedWindowElement(pid: pid)
        guard let element = focused.element else {
            if focused.status == .noValue {
                return content("\(name) has no frontmost window", "")
            }
            return unreadable(
                focused.status,
                "Zonogy can't find the frontmost \(name) window",
                "Reading the focused window (AXFocusedWindow) of \(name) failed."
            )
        }
        guard let identifier = windowController.externalIdentifier(for: element) else {
            return content(cantManage, "macOS reports no window number (CGWindowID) for it, so Zonogy can't track it.")
        }
        // The window as it shows on screen, outlined while the panel describes it: the focused window
        // can be one the user doesn't expect, such as a palette.
        let screenFrame = WindowServerWindowList.onScreenWindowRowsFrontToBack()?
            .first { $0.windowNumber == identifier.cgWindowId && !$0.frame.isEmpty }?.frame
        let outlined = screenFrame == nil ? ", which isn't on screen," : ", outlined in red,"

        // The exceptions in effect, which a save in Preferences changes at once.
        let read = windowController.managementFacts(
            of: element,
            application: application,
            rule: configuration.applicationExceptionPolicy.rule(forBundleIdentifier: bundleId)
        )
        guard let facts = read.facts else {
            return unreadable(read.status, cantManage, "Reading the attributes of the window\(outlined) failed.", outline: screenFrame)
        }
        func diagnose(_ entries: [ExceptionsPreferencesEntry]) -> WindowManagementDiagnosis {
            WindowManagementDiagnosis(
                appName: name,
                bundleIdentifier: bundleId,
                activationPolicy: application.activationPolicy,
                window: facts,
                entries: entries
            )
        }
        let diagnosis = diagnose(configuration.exceptionsEntries)
        let checks = Self.details(of: diagnosis, withChanges: false)

        // Placing a full-screen window would move it out of its full-screen display. The tracker
        // knows only apps Zonogy manages, whose full-screen windows pause their displays, so
        // AXFullScreen is read too.
        let pausesDisplay = fullScreenTracker.displayId(forCgWindowId: CGWindowID(identifier.cgWindowId), pid: pid) != nil
        if pausesDisplay || FullScreenTracker.isWindowFullScreen(element: element) {
            return content(
                "This \(name) window is in full screen",
                pausesDisplay
                    ? "The window\(outlined) pauses Zonogy on its display while it's in full screen, and Zonogy doesn't place it."
                    : "Zonogy doesn't place the window\(outlined) while it's in full screen.",
                details: checks,
                outline: screenFrame
            )
        }
        if let tracked = windowController.managedWindow(matching: element, identifier: identifier) {
            let zone = tracked.isInFloatingZone ? "the floating zone" : tracked.isPlacedInZone ? "a tiling zone" : "no zone"
            // A managed window can fail a check later, such as in a zone shorter than the minimum height.
            let checkedOnce = diagnosis.passesEveryCheck ? "" : " Zonogy checks a window when it starts managing it, not when the window changes later."
            return content(
                "Zonogy manages this \(name) window",
                "The window\(outlined) is in \(zone).\(checkedOnce) "
                    + "Click Edit Exception to open exception settings that apply to this app in Preferences.",
                details: checks,
                outline: screenFrame
            )
        }

        let window = "\(facts.title.isEmpty ? "An untitled window" : "The window “\(facts.title)”") of \(name)\(outlined)"
        // A window that passes every check may just not have been checked since it last changed, such
        // as by growing taller.
        if diagnosis.passesEveryCheck {
            return content(
                "Zonogy doesn't manage this \(name) window",
                "\(window) passes every check below but failed one when Zonogy last checked it. "
                    + "Click Manage Window to put it in a zone.",
                details: checks,
                outline: screenFrame,
                action: WindowInspectorPanel.Action(title: "Manage Window") { [weak self] in
                    self?.manageWindow(element, pid: pid)
                }
            )
        }
        if diagnosis.fixedEntry != nil {
            return content(
                "Zonogy doesn't manage this \(name) window",
                "\(window) fails the checks below. "
                    + "Click Add Exception to make the changes listed below and put it in a zone.",
                details: Self.details(of: diagnosis, withChanges: true),
                outline: screenFrame,
                action: WindowInspectorPanel.Action(title: "Add Exception") { [weak self] in
                    self?.addException(diagnose, shown: diagnosis.changes, thenManage: element, pid: pid)
                }
            )
        }
        return content(cantManage, "\(window) fails a check below that no exception can change.", details: checks, outline: screenFrame)
    }

    /// Changes the exceptions as config.json holds them now, as `diagnose` finds would let Zonogy
    /// manage the window, then manages the window. If an edit of config.json calls for other changes
    /// than the panel showed (`shown`), it makes none, and the panel shows the new ones instead.
    private func addException(
        _ diagnose: ([ExceptionsPreferencesEntry]) -> WindowManagementDiagnosis,
        shown: [WindowManagementDiagnosis.Change],
        thenManage element: AXUIElement,
        pid: pid_t
    ) {
        guard let entries = ExceptionsConfigurationStore.loadEntries() else {
            showUnreadableConfig()
            return
        }
        let diagnosis = diagnose(entries)
        guard diagnosis.changes == shown else {
            reloadExceptionPolicy()  // The panel follows the policy.
            return
        }
        if let entry = diagnosis.fixedEntry {
            guard ExceptionsConfigurationStore.saveEntry(entry) else {
                return
            }
            Logger.debug("Inspect Frontmost Window: saved the exception for \(diagnosis.bundleIdentifier)")
        }
        // Capture follows the new exception at once; the save's notification reloads the rest of the
        // configuration, the Launcher's ignored apps included, soon after.
        reloadExceptionPolicy()
        manageWindow(element, pid: pid)
    }

    /// Says, in place of what the panel shows, that config.json fails to decode, so the panel can't
    /// follow it.
    private func showUnreadableConfig() {
        let content = WindowInspectorPanel.Content(
            title: "Zonogy can't read config.json",
            text: "The file that holds the exceptions fails to decode, so Zonogy keeps the exceptions it last read. "
                + "Fix the file, then choose Inspect Frontmost Window again."
        )
        WindowInspectorPanel.show { content }
    }

    /// Captures the window the panel described unless Zonogy tracks it already (capture places it).
    /// A tracked window in no zone is placed as recapture places one, which leaves out a window that
    /// is minimized or about to be. (The application's focus may have moved since the panel described
    /// the window.)
    private func manageWindow(_ element: AXUIElement, pid: pid_t) {
        guard let window = windowController.captureWindowIfNeeded(
            element: element,
            pid: pid,
            appElement: windowController.accessibilityWatcher.applicationElement(for: pid),
            allowReturningExisting: true,
            notifyDelegate: true
        ) else {
            Logger.debug("Inspect Frontmost Window: the window of pid \(pid) was not captured")
            return
        }
        if placeTrackedButUnzonedWindows(reason: "inspect-frontmost-window", allowedWindowIds: [window.windowId]) > 0 {
            syncWindowsToZones()
        }
    }

    /// The name the panel gives `application`.
    private static func name(of application: NSRunningApplication) -> String {
        application.localizedName ?? application.executableURL?.lastPathComponent ?? "unknown"
    }

    /// The diagnosis as lines the panel shows below its text: the application's Exceptions entry,
    /// each check with a mark, and `withChanges`, the changes Add Exception makes.
    private static func details(of diagnosis: WindowManagementDiagnosis, withChanges: Bool) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        // A list line's wrapped text lines up after its mark.
        let listStyle = NSMutableParagraphStyle()
        listStyle.tabStops = [NSTextTab(textAlignment: .left, location: 16)]
        listStyle.headIndent = 16
        let text = NSMutableAttributedString()
        func append(_ string: String, color: NSColor = .labelColor, style: NSParagraphStyle = .default) {
            text.append(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style]))
        }

        append("Exceptions entry: \(diagnosis.currentEntryDescription)\n")
        for check in diagnosis.checks {
            append("\n")
            append(check.passes ? "✓\t" : "✗\t", color: check.passes ? .systemGreen : .systemRed, style: listStyle)
            append(check.text, style: listStyle)
        }
        if withChanges {
            append("\n\n\(diagnosis.changesIntroduction)")
            for change in diagnosis.changes {
                append("\n•\t\(change.sentence(appName: diagnosis.appName))", style: listStyle)
            }
        }
        return text
    }
}
