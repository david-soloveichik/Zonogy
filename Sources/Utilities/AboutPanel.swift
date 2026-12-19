/// Help → About Zonogy: the standard About panel, with Zonogy's icon and version, the copyright line from
/// Info.plist, and the acknowledgements and licenses of the code Zonogy ships with (Acknowledgements.txt).
import AppKit

enum AboutPanel {
    /// Stable tag so other subsystems can recognize the panel (see `OwnContentWindows`).
    static let windowIdentifier = NSUserInterfaceItemIdentifier("ZonogyAboutPanel")

    static var options: [NSApplication.AboutPanelOptionKey: Any] {
        // An unbundled debug run has no icon of its own, so it shows the repository's copy.
        let icon: NSImage = BundledResource.path("icon.png").flatMap(NSImage.init(contentsOfFile:))
            ?? NSApp.applicationIconImage
        var options: [NSApplication.AboutPanelOptionKey: Any] = [
            .applicationIcon: icon,
            .applicationVersion: AppVersion.marketingVersion,
            // Empty rather than absent: AppKit would fall back to CFBundleVersion alone.
            .version: AppVersion.buildDetail ?? "",
        ]
        if let path = BundledResource.path("Acknowledgements.txt"),
           let text = try? String(contentsOfFile: path, encoding: .utf8) {
            options[.credits] = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.labelColor,
            ])
        }
        return options
    }

    static func show() {
        let options = options
        let existingWindows = Set(NSApp.windows.map(ObjectIdentifier.init))
        NSApp.orderFrontStandardAboutPanel(options: options)
        // AppKit creates the panel on first use. It floats like Preferences, so that it never opens behind it.
        for window in NSApp.windows where window.isVisible && !existingWindows.contains(ObjectIdentifier(window)) {
            window.identifier = windowIdentifier
            window.level = .floating
        }
        NSApp.activate()
    }
}
