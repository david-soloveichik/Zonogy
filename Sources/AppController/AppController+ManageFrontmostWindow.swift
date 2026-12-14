/// The menu bar's Manage Frontmost Window command: lists the checks Zonogy makes of the frontmost
/// window and its application and, when exceptions would let Zonogy manage the window, offers to
/// add them, then manages the window.
import AppKit

extension AppController {
    func manageFrontmostWindow() {
        // Opening a menu bar menu leaves the frontmost application in front.
        guard let application = NSWorkspace.shared.frontmostApplication,
              application.processIdentifier != getpid() else {
            return
        }
        // Like opening Preferences, this picks up edits to config.json (and adds the bundled defaults
        // it lacks), so the checks below and the capture after them follow the file.
        guard reloadConfiguration(), let entries = ExceptionsConfigurationStore.loadEntries() else {
            showUnreadableConfigAlert(for: application)
            return
        }
        let pid = application.processIdentifier
        let processName = application.executableURL?.lastPathComponent ?? "unknown"
        let name = Self.name(of: application)
        let cantManage = "Zonogy can't manage this \(name) window"
        // An application that doesn't answer may answer later.
        func showUnreadable(_ status: AXError, _ title: String, _ text: String, outline: CGRect? = nil) {
            if status == .cannotComplete {
                showManageWindowAlert(
                    "\(name) isn't responding",
                    "Its Accessibility requests time out, so Zonogy can't read its windows. Try again once it responds.",
                    outline: outline,
                    for: application
                )
            } else {
                showManageWindowAlert(title, "\(text) (AXError \(status.logName), \(status.rawValue))", outline: outline, for: application)
            }
        }

        guard let bundleId = configuration.applicationExceptionPolicy.bundleIdentifier(of: application) else {
            showManageWindowAlert(
                cantManage,
                "Its process, \(processName), has no bundle identifier, so no Exceptions entry can name it. For a process "
                    + "whose executable is inside an app bundle, such as a Java app's java, add its name to "
                    + "deriveBundleIdFromPathForProcesses in config.json.",
                    for: application
            )
            return
        }
        guard !isXpcOrHelperProcess(application) else {
            showManageWindowAlert(
                cantManage,
                "\(name) is an XPC service, and Zonogy never manages those.",
                for: application
            )
            return
        }

        let focused = windowController.focusedWindowElement(pid: pid)
        guard let element = focused.element else {
            showUnreadable(
                focused.status,
                "Zonogy can't find the frontmost \(name) window",
                "Reading the focused window (AXFocusedWindow) of \(name) failed."
            )
            return
        }
        guard let identifier = windowController.externalIdentifier(for: element) else {
            showManageWindowAlert(
                cantManage,
                "macOS reports no window number (CGWindowID) for it, so Zonogy can't track it.",
                for: application
            )
            return
        }
        // The window as it shows on screen, outlined while an alert describes it: the focused window
        // can be one the user doesn't expect, such as a palette.
        let screenFrame = WindowServerWindowList.onScreenWindowRowsFrontToBack()?
            .first { $0.windowNumber == identifier.cgWindowId && !$0.frame.isEmpty }?.frame
        let outlined = screenFrame == nil ? ", which isn't on screen," : ", outlined in red,"
        // Placing a full-screen window would move it out of its full-screen display. (The tracker
        // knows only apps Zonogy manages, so AXFullScreen is read too.)
        guard !FullScreenTracker.isWindowFullScreen(element: element),
              fullScreenTracker.displayId(forCgWindowId: CGWindowID(identifier.cgWindowId), pid: pid) == nil else {
            showManageWindowAlert(
                "This \(name) window is in full screen",
                "The window\(outlined) pauses Zonogy on its display while it's in full screen, and Zonogy doesn't place it.",
                outline: screenFrame,
                for: application
            )
            return
        }
        // A tracked window met the criteria when Zonogy found it; one in no zone is on its way into one.
        if let tracked = windowController.managedWindow(matching: element) {
            if tracked.isPlacedInZone {
                showManageWindowAlert(
                    "Zonogy already manages this \(name) window",
                    "The window\(outlined) is in \(tracked.isInFloatingZone ? "the floating zone" : "a tiling zone"). "
                        + "To have Zonogy ignore it, add or edit the entry for \(name) in "
                        + "Preferences\u{00A0}→\u{00A0}Exceptions.",  // a path kept on one line
                    outline: screenFrame,
                    for: application
                )
            } else {
                manageWindow(element, pid: pid)
            }
            return
        }

        let read = windowController.managementFacts(
            of: element,
            application: application,
            rule: ExceptionsPreferencesEntry.entry(appliedTo: bundleId, in: entries)?.rule
        )
        guard let facts = read.facts else {
            showUnreadable(read.status, cantManage, "Reading the attributes of the window\(outlined) failed.", outline: screenFrame)
            return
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
        let diagnosis = diagnose(entries)
        Logger.debug(
            "Manage Frontmost Window: focused window of \(bundleId) (pid \(pid)): " +
                (diagnosis.passesEveryCheck ? "passes every check" : "fails \(diagnosis.checks.filter { !$0.passes }.count) check(s), changes: \(diagnosis.changes.count)")
        )

        let window = "\(facts.title.isEmpty ? "An untitled window" : "The window “\(facts.title)”") of \(name)\(outlined)"
        if diagnosis.fixedEntry != nil {
            showManageWindowAlert(
                "Zonogy doesn't manage this \(name) window",
                "\(window) fails the checks below.",
                details: diagnosis,
                outline: screenFrame,
                action: "Add Exception",
                for: application
            ) { [weak self] in
                guard let self else {
                    return
                }
                // The exceptions may have changed while the alert was open, so the changes are made
                // to them as they are now.
                guard let currentEntries = ExceptionsConfigurationStore.loadEntries() else {
                    showUnreadableConfigAlert(for: application)
                    return
                }
                if let entry = diagnose(currentEntries).fixedEntry {
                    guard ExceptionsConfigurationStore.saveEntry(entry) else {
                        return
                    }
                    Logger.debug("Manage Frontmost Window: saved the exception for \(bundleId)")
                }
                // Capture follows the new exception at once; the save's notification reloads the
                // rest of the configuration, the Launcher's ignored apps included, soon after.
                reloadExceptionPolicy()
                manageWindow(element, pid: pid)
            }
            return
        }
        if !diagnosis.passesEveryCheck {
            showManageWindowAlert(
                cantManage,
                "\(window) fails a check below that no exception can change.",
                details: diagnosis,
                outline: screenFrame,
                for: application
            )
            return
        }
        // (A window that passes every check may just not have been checked since it last changed,
        // such as by growing taller.)
        manageWindow(element, pid: pid)
    }

    /// Says that config.json fails to decode, so the command can't follow it.
    private func showUnreadableConfigAlert(for application: NSRunningApplication) {
        showManageWindowAlert(
            "Zonogy can't read config.json",
            "The file that holds the exceptions fails to decode, so Zonogy keeps the exceptions it last read. Fix the file, then try again.",
            for: application
        )
    }

    /// Captures the window the alert described unless Zonogy tracks it already (capture places it).
    /// A tracked window in no zone is placed as recapture places one, which leaves out a window that
    /// is minimized or about to be. (The application's focus may have moved while the alert was open.)
    private func manageWindow(_ element: AXUIElement, pid: pid_t) {
        guard let window = windowController.captureWindowIfNeeded(
            element: element,
            pid: pid,
            appElement: windowController.accessibilityWatcher.applicationElement(for: pid),
            allowReturningExisting: true,
            notifyDelegate: true
        ) else {
            Logger.debug("Manage Frontmost Window: the window of pid \(pid) was not captured")
            return
        }
        if placeTrackedButUnzonedWindows(reason: "manage-frontmost-window", allowedWindowIds: [window.windowId]) > 0 {
            syncWindowsToZones()
        }
    }

    /// The name alerts give `application`.
    private static func name(of application: NSRunningApplication) -> String {
        application.localizedName ?? application.executableURL?.lastPathComponent ?? "unknown"
    }

    /// Shows an alert with the application's icon, badged with Zonogy's, about its frontmost window:
    /// the application's name and bundle identifier under its title, the diagnosis's details below its
    /// text, and the window's on-screen frame (global coordinates, as the WindowServer reports it)
    /// outlined in red. The alert leaves the application active. With an `action`, the alert offers it
    /// beside Cancel and runs `onAction` when it is chosen.
    private func showManageWindowAlert(
        _ title: String,
        _ text: String,
        details: WindowManagementDiagnosis? = nil,
        outline: CGRect? = nil,
        action: String? = nil,
        for application: NSRunningApplication,
        onAction: @escaping () -> Void = {}
    ) {
        let cocoaOutline = outline.map {
            CoordinateConversion.accessibilityToCocoa(accessibilityFrame: $0, primaryScreenBounds: primaryScreenBounds)
        }
        // Below the alert and centered on the window's edges, so half of it shows even at a display's
        // edge or around a window that floats above it.
        let borderWidth: CGFloat = 4
        let outlineWindow = cocoaOutline.map { frame in
            let window = BorderOverlayWindow(
                borderColor: .systemRed,
                borderWidth: borderWidth,
                windowLevel: NSWindow.Level(rawValue: NSWindow.Level.modalPanel.rawValue - 1)
            )
            window.setFrame(frame.insetBy(dx: -borderWidth / 2, dy: -borderWidth / 2), display: true)
            window.orderFrontRegardless()
            return window
        }
        // The bundle identifier Zonogy knows the application by, which Exceptions entries name.
        let bundleId = configuration.applicationExceptionPolicy.bundleIdentifier(of: application) ?? "no bundle identifier"
        NonActivatingAlertPanel.show(
            title: title,
            subtitle: "\(Self.name(of: application)) (\(bundleId))",
            text: text,
            icon: application.icon,
            accessoryView: details.map(manageWindowDetailsView),
            action: action,
            avoiding: cocoaOutline
        ) { accepted in
            outlineWindow?.close()
            if accepted {
                onAction()
            }
        }
    }

    /// The diagnosis as text the alert shows below its own: the application's Exceptions entry, each
    /// check with a mark, and when an exception can help, the changes Add Exception makes.
    private func manageWindowDetailsView(_ diagnosis: WindowManagementDiagnosis) -> NSView {
        let width: CGFloat = 420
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
        if diagnosis.fixedEntry != nil {
            append("\n\n\(diagnosis.changesIntroduction)")
            for change in diagnosis.changes {
                append("\n•\t\(change.sentence(appName: diagnosis.appName))", style: listStyle)
            }
        }

        let label = NSTextField(wrappingLabelWithString: "")
        label.attributedStringValue = text
        label.isSelectable = true
        label.preferredMaxLayoutWidth = width
        label.setFrameSize(NSSize(width: width, height: label.fittingSize.height))
        return label
    }
}
