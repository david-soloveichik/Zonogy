import AppKit
import QuartzCore

/// Shared button for the placeholder's glass controls (highlight-colored button and search pill).
/// Accepts first mouse clicks in non-activating panels (standard NSButton returns false
/// for acceptsFirstMouse, which can cause clicks to be ignored when the window is
/// inactive) and brightens subtly while the cursor hovers over it. Its glass layers take
/// their colors from the overlay appearance and are rebuilt when it changes.
final class PlaceholderGlassButton: NSButton {
    private enum LayerName {
        static let closeButtonBase = "placeholder.close.base"
        static let closeButtonSheen = "placeholder.close.sheen"
        static let closeButtonInnerRing = "placeholder.close.inner-ring"
        static let searchPillBase = "placeholder.search.base"
    }

    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered = false
    private var fillGradient: CAGradientLayer?
    private var normalFillColors: [CGColor] = []
    private var hoverFillColors: [CGColor] = []

    /// Keeps the hover highlight on regardless of the cursor (used on the search pill
    /// while the Launcher, which the pill represents, is open on its zone).
    var isHighlightPinned = false {
        didSet {
            if isHighlightPinned != oldValue {
                updateFillHighlight()
            }
        }
    }

    /// Registers the control's fill gradient and resting colors. While hovered (or
    /// pinned), the fill recolors to the same colors blended toward white by
    /// `hoverHighlightFraction` — the standard state-layer math applied to the fill.
    private func setFill(_ gradient: CAGradientLayer, colors: [NSColor], hoverHighlightFraction: CGFloat) {
        // Standalone layers animate `colors` implicitly at the default duration, which
        // would race the explicit hover fade and snap mid-transition when it ends.
        gradient.actions = ["colors": NSNull()]
        fillGradient = gradient
        normalFillColors = colors.map { $0.cgColor }
        // Blending toward white at the scaled opacity keeps the hover color scaled too.
        let hoverWhite = OverlayAppearance.white(1)
        hoverFillColors = colors.map {
            ($0.blended(withFraction: hoverHighlightFraction, of: hoverWhite) ?? $0).cgColor
        }
        gradient.colors = (isHovered || isHighlightPinned) ? hoverFillColors : normalFillColors
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        // Control tracking swallows the mouse-up before the panel's sendEvent can see it;
        // super returns once the press ends, so report it here instead.
        (window as? PlaceholderPanel)?.onLeftPressEnded?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        // .activeAlways: placeholder panels never become key, so hover must work while
        // Zonogy is not the active application.
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        updateFillHighlight()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        updateFillHighlight()
    }

    /// Fades the fill between its resting and hover colors.
    private func updateFillHighlight() {
        guard let fillGradient else { return }
        let highlighted = isHovered || isHighlightPinned
        let target = highlighted ? hoverFillColors : normalFillColors
        let fade = CABasicAnimation(keyPath: "colors")
        fade.fromValue = fillGradient.presentation()?.colors ?? fillGradient.colors
        fade.toValue = target
        fade.duration = highlighted ? 0.12 : 0.25
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fillGradient.colors = target
        fillGradient.add(fade, forKey: "hoverHighlight")
    }

    /// Round highlight-colored glass of the close/put-away button. Glass layers go to fixed
    /// indices at the bottom so a rebuild keeps them under the title, which AppKit adds as a
    /// subview layer on first display.
    func applyCloseButtonGlassStyle() {
        guard let layer else { return }
        let buttonSize = bounds.height
        layer.masksToBounds = false
        layer.cornerRadius = buttonSize / 2
        layer.borderWidth = 1.1
        layer.borderColor = OverlayAppearance.white(0.32).cgColor
        layer.shadowColor = NSColor.black.withAlphaComponent(OverlayAppearance.scaled(0.12)).cgColor
        layer.shadowOpacity = 1.0
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: -1)
        layer.backgroundColor = NSColor.clear.cgColor

        removeSublayers(named: LayerName.closeButtonBase, from: layer)
        removeSublayers(named: LayerName.closeButtonSheen, from: layer)
        removeSublayers(named: LayerName.closeButtonInnerRing, from: layer)

        let baseGradient = CAGradientLayer()
        baseGradient.name = LayerName.closeButtonBase
        baseGradient.frame = layer.bounds
        baseGradient.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        baseGradient.cornerRadius = buttonSize / 2
        baseGradient.startPoint = CGPoint(x: 0.2, y: 1.0)
        baseGradient.endPoint = CGPoint(x: 0.8, y: 0.0)
        layer.insertSublayer(baseGradient, at: 0)
        setFill(
            baseGradient,
            colors: [
                OverlayAppearance.highlight(0.56),
                OverlayAppearance.highlight(0.28)
            ],
            hoverHighlightFraction: 0.25
        )

        let sheen = CAGradientLayer()
        sheen.name = LayerName.closeButtonSheen
        sheen.frame = layer.bounds.insetBy(dx: 1, dy: 1)
        sheen.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        sheen.cornerRadius = max(0, buttonSize / 2 - 1)
        sheen.colors = [
            OverlayAppearance.white(0.24).cgColor,
            OverlayAppearance.white(0.08).cgColor,
            NSColor.clear.cgColor
        ]
        sheen.locations = [0.0, 0.35, 1.0]
        sheen.startPoint = CGPoint(x: 0.5, y: 1.0)
        sheen.endPoint = CGPoint(x: 0.5, y: 0.0)
        layer.insertSublayer(sheen, at: 1)

        let innerRing = CAShapeLayer()
        innerRing.name = LayerName.closeButtonInnerRing
        innerRing.frame = layer.bounds
        innerRing.path = CGPath(
            ellipseIn: layer.bounds.insetBy(dx: 1.4, dy: 1.4),
            transform: nil
        )
        innerRing.fillColor = NSColor.clear.cgColor
        innerRing.strokeColor = OverlayAppearance.white(0.2).cgColor
        innerRing.lineWidth = 1
        layer.insertSublayer(innerRing, at: 2)
    }

    /// Frosted white glass of the search pill (its magnifying-glass icon is a subview above it).
    /// The pill's own corner radius tracks its width in the placeholder's layout.
    func applySearchPillGlassStyle() {
        guard let layer else { return }
        layer.borderWidth = 1
        layer.borderColor = OverlayAppearance.white(0.16).cgColor
        layer.backgroundColor = NSColor.clear.cgColor

        removeSublayers(named: LayerName.searchPillBase, from: layer)

        let gradient = CAGradientLayer()
        gradient.name = LayerName.searchPillBase
        gradient.frame = layer.bounds
        gradient.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        // Core Animation clamps the radius when the pill is narrower than it is tall.
        gradient.cornerRadius = bounds.height / 2
        gradient.startPoint = CGPoint(x: 0.1, y: 1.0)
        gradient.endPoint = CGPoint(x: 0.9, y: 0.0)
        layer.insertSublayer(gradient, at: 0)
        setFill(
            gradient,
            colors: [
                OverlayAppearance.white(0.36),
                OverlayAppearance.white(0.1)
            ],
            hoverHighlightFraction: 0.1
        )
    }

    private func removeSublayers(named layerName: String, from layer: CALayer) {
        layer.sublayers?.filter { $0.name == layerName }.forEach { $0.removeFromSuperlayer() }
    }
}
