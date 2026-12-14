/// Plays one of the tour's scenes: an animated SVG from Resources/Tour, drawn by scripts/tour-*.py, with its
/// keycaps showing the current shortcuts (see TourKeycaps). It shows the tour's still pictures the same way.
/// A scene animates with CSS keyframes, which takes a web view to play. It is only a picture: scripting is off,
/// and the view takes no clicks or scrolling.
/// One web view plays every scene, passed from page to page until the tour closes: a new web view first starts
/// a web content process of its own, which takes a moment, so the stage shows a spinner meanwhile.
import AppKit
import WebKit

final class TourSceneView: NSView, WKNavigationDelegate {
    /// The scenes' stage color, shown until a scene has drawn.
    private static let stageColor = NSColor(srgbRed: 0x0e / 255.0, green: 0x12 / 255.0, blue: 0x21 / 255.0, alpha: 1)

    /// The web view that plays the scenes, kept from page to page until the tour closes.
    private static var webView: WKWebView?
    /// Whether that web view has drawn a scene yet. Until then it is starting, and the spinner turns.
    private static var hasDrawn = false

    /// The scene's file, or nil if it is missing.
    private let path: String?
    /// Turns beneath the web view while it starts.
    private let spinner = NSProgressIndicator()

    /// `scene` names a file in Resources/Tour, without its extension.
    init(scene: String) {
        path = Self.path(of: scene)
        super.init(frame: .zero)
        if path == nil {
            Logger.error("Tour scene \(scene) is missing")
        }
        wantsLayer = true
        layer?.backgroundColor = Self.stageColor.cgColor
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        heightAnchor.constraint(equalTo: widthAnchor, multiplier: 1 / Self.aspectRatio(ofSceneAt: path)).isActive = true

        spinner.style = .spinning
        spinner.isDisplayedWhenStopped = false
        spinner.appearance = NSAppearance(named: .darkAqua)  // The stage is dark in either appearance.
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    private static func path(of scene: String) -> String? {
        BundledResource.path("Tour/\(scene).svg")
    }

    /// Width over height of a scene, from the `viewBox` its file opens with.
    private static func aspectRatio(ofSceneAt path: String?) -> CGFloat {
        let numbers = attribute("viewBox", ofSceneAt: path)?.split(separator: " ").compactMap { Double($0) } ?? []
        guard numbers.count == 4, numbers[3] > 0 else {
            return 1.5
        }
        return numbers[2] / numbers[3]
    }

    /// The places that scene `scene` marks for arrows to point at (see TourCalloutsView), as fractions of its width
    /// and height from its top left corner: the `data-marks` its file opens with, such as "0.12,0.5 0.12,0.9".
    static func marks(of scene: String) -> [CGPoint] {
        let pairs = attribute("data-marks", ofSceneAt: path(of: scene))?.split(separator: " ") ?? []
        return pairs.compactMap { pair in
            let numbers = pair.split(separator: ",").compactMap { Double($0) }
            return numbers.count == 2 ? CGPoint(x: numbers[0], y: numbers[1]) : nil
        }
    }

    /// The value of attribute `name` in the tag a scene's file opens with.
    private static func attribute(_ name: String, ofSceneAt path: String?) -> String? {
        guard let path, let file = FileHandle(forReadingAtPath: path) else {
            return nil
        }
        // Decoded leniently: the 300 bytes can end inside a character of the title that follows the tag.
        let opening = String(decoding: file.readData(ofLength: 300), as: UTF8.self)
        return opening.components(separatedBy: " \(name)=\"").dropFirst().first.map { String($0.prefix { $0 != "\"" }) }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The scene loads once it is on screen, so a page that is only being measured costs nothing.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let path,
              let scene = try? String(contentsOfFile: path, encoding: .utf8) else { return }

        if !Self.hasDrawn {
            spinner.startAnimation(nil)
        }
        let webView = Self.takeWebView()
        webView.frame = bounds
        // Hidden until the scene has drawn: a new web view is white, and a passed one shows the last scene.
        webView.alphaValue = 0
        webView.navigationDelegate = self
        addSubview(webView)
        webView.load(
            Data(TourKeycaps.fill(scene).utf8), mimeType: "image/svg+xml", characterEncodingName: "UTF-8",
            baseURL: URL(fileURLWithPath: path))
    }

    /// The scenes' web view, made on first use.
    private static func takeWebView() -> WKWebView {
        if let webView {
            return webView
        }
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let made = PictureWebView(frame: .zero, configuration: configuration)
        made.autoresizingMask = [.width, .height]
        made.underPageBackgroundColor = stageColor
        webView = made
        return made
    }

    /// Lets go of the scenes' web view, so a closed tour holds none.
    static func releaseWebView() {
        webView?.removeFromSuperview()
        webView = nil
        hasDrawn = false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Self.hasDrawn = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            webView.animator().alphaValue = 1
        } completionHandler: { [spinner] in
            spinner.stopAnimation(nil)
        }
    }
}

/// A web view that only shows its page: the mouse passes through it, and it takes no keys (as first
/// responder it would keep the arrow keys from turning the tour's pages).
private final class PictureWebView: WKWebView {
    override var acceptsFirstResponder: Bool {
        false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
