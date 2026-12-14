/// Controls the preferences window with tabbed interface
import AppKit

/// A Preferences pane whose contents are backed by an on-disk config file
/// (`config.json` / `launcher-config.json`). Such panes read their file once in
/// `viewDidLoad`; conforming lets the window re-read it each time Preferences opens,
/// so the UI reflects external edits instead of showing—or saving over—stale cached data.
protocol ReloadablePreferencesPane: AnyObject {
    func reloadFromDisk()
}

final class PreferencesWindowController: NSWindowController {
    static let shared = PreferencesWindowController()

    /// Stable tag so other subsystems can recognize the Preferences window (see
    /// `OwnContentWindows`) without forcing this singleton to instantiate.
    static let windowIdentifier = NSUserInterfaceItemIdentifier("ZonogyPreferences")

    /// Height reserved for the Preferences toolbar above an attached sheet.
    static let sheetToolbarAllowance: CGFloat = 120

    private var tabViewController: NSTabViewController?
    private let exceptionsViewController = ExceptionsPreferencesViewController()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 525),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Zonogy Preferences"
        window.identifier = Self.windowIdentifier
        window.level = .floating
        window.center()

        super.init(window: window)

        setupTabViewController()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupTabViewController() {
        let tabVC = NSTabViewController()
        tabVC.tabStyle = .toolbar
        // General tab
        let generalVC = GeneralPreferencesViewController()
        let generalItem = NSTabViewItem(viewController: generalVC)
        generalItem.label = "General"
        generalItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "General")
        tabVC.addTabViewItem(generalItem)

        // Zones tab
        let zonesVC = ZonesPreferencesViewController()
        let zonesItem = NSTabViewItem(viewController: zonesVC)
        zonesItem.label = "Zones"
        zonesItem.image = Self.zonesTabImage()
        tabVC.addTabViewItem(zonesItem)

        // Keyboard Shortcuts tab
        let shortcutsVC = KeyboardShortcutsViewController()
        let shortcutsItem = NSTabViewItem(viewController: shortcutsVC)
        shortcutsItem.label = "Shortcuts"
        shortcutsItem.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Keyboard Shortcuts")
        tabVC.addTabViewItem(shortcutsItem)

        // Exceptions tab
        let exceptionsItem = NSTabViewItem(viewController: exceptionsViewController)
        exceptionsItem.label = "Exceptions"
        exceptionsItem.image = NSImage(systemSymbolName: "exclamationmark.circle", accessibilityDescription: "Exceptions")
        tabVC.addTabViewItem(exceptionsItem)

        // Launcher tab
        let launcherVC = LauncherPreferencesViewController()
        let launcherItem = NSTabViewItem(viewController: launcherVC)
        launcherItem.label = "Launcher"
        launcherItem.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Launcher")
        tabVC.addTabViewItem(launcherItem)

        // WinShot Snapshots tab
        let winShotVC = WinShotSnapshotsPreferencesViewController()
        let winShotItem = NSTabViewItem(viewController: winShotVC)
        winShotItem.label = "Snapshots"
        winShotItem.image = NSImage(systemSymbolName: "camera", accessibilityDescription: "Snapshots")
        tabVC.addTabViewItem(winShotItem)

        // Experimental tab
        let experimentalVC = ExperimentalPreferencesViewController()
        let experimentalItem = NSTabViewItem(viewController: experimentalVC)
        experimentalItem.label = "Experimental"
        experimentalItem.image = NSImage(systemSymbolName: "flask", accessibilityDescription: "Experimental")
        tabVC.addTabViewItem(experimentalItem)

        // Debug tab
        let debugVC = DebugPreferencesViewController()
        let debugItem = NSTabViewItem(viewController: debugVC)
        debugItem.label = "Debug"
        debugItem.image = NSImage(systemSymbolName: "ladybug", accessibilityDescription: "Debug")
        tabVC.addTabViewItem(debugItem)

        window?.contentViewController = tabVC
        self.tabViewController = tabVC
    }

    /// Template toolbar icon for the Zones tab, drawn to match the SF Symbols rectangle
    /// family (no system symbol shows this arrangement): the typical three-zone arrangement —
    /// a full-height left column beside a right column split into two stacked zones.
    private static func zonesTabImage() -> NSImage {
        let size = NSSize(width: 19, height: 14)
        let lineWidth: CGFloat = 1.3
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()

            let outer = NSBezierPath(
                roundedRect: NSRect(x: 0, y: 0, width: size.width, height: size.height).insetBy(dx: lineWidth / 2, dy: lineWidth / 2),
                xRadius: 2.5,
                yRadius: 2.5
            )
            outer.lineWidth = lineWidth
            outer.stroke()

            let dividers = NSBezierPath()
            dividers.move(to: NSPoint(x: size.width / 2, y: lineWidth / 2))
            dividers.line(to: NSPoint(x: size.width / 2, y: size.height - lineWidth / 2))
            dividers.move(to: NSPoint(x: size.width / 2, y: size.height / 2))
            dividers.line(to: NSPoint(x: size.width - lineWidth / 2, y: size.height / 2))
            dividers.lineWidth = lineWidth
            dividers.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Zones"
        return image
    }

    func showWindow() {
        // Commit any in-progress field edit (e.g. a Launcher alias being typed) before
        // reloading, so reopening Preferences while it is already open refreshes from disk
        // without discarding the user's uncommitted text.
        window?.makeFirstResponder(nil)
        reloadConfigBackedPanes()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Shows the Exceptions tab with the entry `bundleIdentifier` follows open (see
    /// `ExceptionsPreferencesViewController.editEntry(appliedTo:)`). Call after `showWindow`.
    func editException(appliedTo bundleIdentifier: String) {
        guard let tabViewController,
              let index = tabViewController.tabViewItems.firstIndex(where: { $0.viewController === exceptionsViewController }) else {
            return
        }
        tabViewController.selectedTabViewItemIndex = index
        exceptionsViewController.editEntry(appliedTo: bundleIdentifier)
    }

    /// Re-read on-disk config into the config-backed panes so reopening Preferences after an
    /// external edit (or a runtime reload) shows current data instead of stale cached entries.
    private func reloadConfigBackedPanes() {
        tabViewController?.children
            .compactMap { $0 as? ReloadablePreferencesPane }
            .forEach { $0.reloadFromDisk() }
    }
}
