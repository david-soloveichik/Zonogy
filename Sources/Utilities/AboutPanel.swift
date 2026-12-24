/// Help → About Zonogy: Zonogy's icon, version and copyright, with the acknowledgements and licenses of the code
/// it ships with (Acknowledgements.txt) in a sheet.
import AppKit
import SwiftUI

enum AboutPanel {
    /// Stable tag so other subsystems can recognize the panel (see `OwnContentWindows`).
    static let windowIdentifier = NSUserInterfaceItemIdentifier("ZonogyAboutPanel")

    private static let window: NSWindow = {
        let window = NSWindow(contentViewController: NSHostingController(rootView: AboutView()))
        window.styleMask = [.titled, .closable]
        window.title = "About Zonogy"
        // The content shows the name, so the title bar is left with only its buttons.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.identifier = windowIdentifier
        window.isReleasedWhenClosed = false
        // Floats like Preferences, so that it never opens behind it.
        window.level = .floating
        return window
    }()

    static func show() {
        if !window.isVisible {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

private struct AboutView: View {
    @State private var showsAcknowledgements = false

    /// An unbundled debug run has no icon of its own, so it shows the repository's copy.
    private static let icon: NSImage = BundledResource.path("icon.png").flatMap(NSImage.init(contentsOfFile:))
        ?? NSApp.applicationIconImage
    private static let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? ""

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: Self.icon)
                .resizable()
                .frame(width: 128, height: 128)
            Text("Zonogy")
                .font(.system(size: 28, weight: .bold))
                .padding(.top, 8)
            Text(AppVersion.aboutDisplayString)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.top, 4)
            Button("Acknowledgements") { showsAcknowledgements = true }
                .padding(.top, 20)
            Text(Self.copyright)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.top, 20)
        }
        .padding([.horizontal, .bottom], 24)
        .frame(width: 360)
        .sheet(isPresented: $showsAcknowledgements) { AcknowledgementsView() }
    }
}

private struct AcknowledgementsView: View {
    @Environment(\.dismiss) private var dismiss

    private static let text = BundledResource.path("Acknowledgements.txt")
        .flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(Self.text)
                    .font(.system(size: 11))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            Divider()
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(16)
        }
        .frame(width: 480, height: 400)
    }
}
