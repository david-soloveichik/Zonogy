import AppKit
import QuartzCore

/// Draws the placeholder, lays out its controls, and handles clicks and drops.
final class PlaceholderContentView: NSView {
    weak var manager: PlaceholderManager?
    private(set) var screenId: CGDirectDisplayID
    private(set) var zoneIndex: Int
    private var closeButton: PlaceholderGlassButton?
    private var searchPill: PlaceholderGlassButton?
    private var searchPillIconView: NSImageView?

    /// Fill that makes the window server treat the interior as part of the window for
    /// click/drag hit-testing (fully transparent pixels would pass clicks through). Normally
    /// visually imperceptible; the debug toggle (Preferences → Debug) paints it visibly so
    /// the pass-through holes stand out as clear cut-outs. Any nonzero alpha catches clicks,
    /// so the visible debug fill hit-tests identically. AppController refreshes live
    /// placeholders when the toggle changes; new views read the persisted setting here.
    private static var hitTestFillColor: CGColor {
        let debugShowsHoles = DebugPreferencesStore.loadShowPlaceholderPassThroughHoles()
        return NSColor.black.withAlphaComponent(debugShowsHoles ? 0.35 : 1.0 / 255.0).cgColor
    }

    /// Draws the click-catching interior. Its path is the rounded placeholder shape minus the
    /// current pass-through holes, so clicks over those holes reach the window behind while the
    /// rest of the placeholder (and its buttons, which are opaque subviews) keeps catching clicks.
    private let hitTestBackgroundLayer = CAShapeLayer()

    /// Pass-through hole rects in view coordinates.
    private var passThroughHoles: [CGRect] = []

    /// While set, an external drag passes through the placeholder to whatever is beneath it:
    /// the interior stops catching the cursor, and the border and controls decline the drop.
    /// (The panel's `ignoresMouseEvents` cannot do this: once it has been set, even back to
    /// false, a window stops passing the cursor through its transparent pixels, which the
    /// pass-through holes rely on.)
    var passesExternalDragsThrough = false {
        didSet {
            hitTestBackgroundLayer.isHidden = passesExternalDragsThrough
            updateBorderAppearance()
        }
    }

    /// True while a drag this placeholder can accept is over it.
    private var isAcceptableDragInside = false {
        didSet {
            if isAcceptableDragInside != oldValue {
                updateBorderAppearance()
            }
        }
    }
    private var isDropHighlighted: Bool {
        isAcceptableDragInside && !passesExternalDragsThrough
    }
    var isTargeted: Bool = false {
        didSet {
            if isTargeted != oldValue {
                updateBorderAppearance()
            }
        }
    }
    /// While the Launcher is open on this zone, the search pill keeps its hover
    /// highlight (the pill represents the Launcher).
    var isLauncherHighlighted: Bool = false {
        didSet {
            if isLauncherHighlighted != oldValue {
                searchPill?.isHighlightPinned = isLauncherHighlighted
            }
        }
    }
    private var normalBorderColor: CGColor { OverlayAppearance.white(0.45).cgColor }
    private var highlightedBorderColor: CGColor { OverlayAppearance.highlight(0.72).cgColor }
    private var targetedBorderColor: CGColor { OverlayAppearance.highlight(0.50).cgColor }

    init(frame: NSRect, manager: PlaceholderManager, screenId: CGDirectDisplayID, zoneIndex: Int) {
        self.manager = manager
        self.screenId = screenId
        self.zoneIndex = zoneIndex
        super.init(frame: frame)
        wantsLayer = true
        ForceClickSuppression.apply(to: self)
        registerForDraggedTypes(ExternalDropParser.registeredPasteboardTypes)
        setUpHitTestBackgroundLayer()
        updateBorderAppearance()
        OverlayAppearance.addObserver(self, selector: #selector(applyOverlayAppearance))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setUpHitTestBackgroundLayer() {
        hitTestBackgroundLayer.fillColor = Self.hitTestFillColor
        hitTestBackgroundLayer.strokeColor = nil
        // Disable implicit animations: an animating path or a fading hide would briefly
        // hit-test stale geometry, and the debug fill toggle should switch instantly, not
        // crossfade.
        hitTestBackgroundLayer.actions = [
            "path": NSNull(),
            "hidden": NSNull(),
            "fillColor": NSNull(),
            "bounds": NSNull(),
            "position": NSNull()
        ]
        layer?.insertSublayer(hitTestBackgroundLayer, at: 0)
        rebuildHitTestBackgroundPath()
    }

    /// Re-apply the hit-test fill after the debug visualization setting changes.
    func refreshHitTestFillColor() {
        hitTestBackgroundLayer.fillColor = Self.hitTestFillColor
    }

    /// Replace the pass-through holes (rects in view coordinates) punched out of the
    /// hit-test background. Returns true when the holes actually changed.
    @discardableResult
    func setPassThroughHoles(_ holes: [CGRect]) -> Bool {
        guard !rectsApproximatelyEqual(holes, passThroughHoles) else {
            return false
        }
        passThroughHoles = holes
        rebuildHitTestBackgroundPath()
        return true
    }

    private func rebuildHitTestBackgroundPath() {
        hitTestBackgroundLayer.frame = bounds
        let roundedBounds = CGPath(
            roundedRect: bounds,
            cornerWidth: windowCornerRadius,
            cornerHeight: windowCornerRadius,
            transform: nil
        )
        guard !passThroughHoles.isEmpty else {
            hitTestBackgroundLayer.path = roundedBounds
            return
        }
        let holesPath = CGMutablePath()
        for hole in passThroughHoles {
            holesPath.addRect(hole)
        }
        hitTestBackgroundLayer.path = roundedBounds.subtracting(holesPath)
    }

    private func rectsApproximatelyEqual(_ lhs: [CGRect], _ rhs: [CGRect], tolerance: CGFloat = 0.5) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy { left, right in
            abs(left.origin.x - right.origin.x) <= tolerance &&
            abs(left.origin.y - right.origin.y) <= tolerance &&
            abs(left.width - right.width) <= tolerance &&
            abs(left.height - right.height) <= tolerance
        }
    }

    override func mouseDown(with event: NSEvent) {
        let locationInView = convert(event.locationInWindow, from: nil)

        // Don't trigger zone activation if clicking on the close/UnderCovers button
        let isOnCloseButton = closeButton?.frame.contains(locationInView) == true

        if !isOnCloseButton {
            manager?.handlePlaceholderActivation(screenId: screenId, zoneIndex: zoneIndex, isDoubleClick: event.clickCount >= 2)
        }
        super.mouseDown(with: event)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    func update(screenId: CGDirectDisplayID, zoneIndex: Int) {
        self.screenId = screenId
        self.zoneIndex = zoneIndex
        updateButtonStyle()
    }

    override func layout() {
        super.layout()
        if let layer = layer {
            layer.cornerRadius = windowCornerRadius
            updateBorderAppearance()
        }
        rebuildHitTestBackgroundPath()
        updateSearchPillLayout()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        isAcceptableDragInside = ExternalDropParser.canAccept(sender)
        guard isDropHighlighted else {
            return []
        }
        manager?.handlePlaceholderExternalDragEntered(screenId: screenId, zoneIndex: zoneIndex)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if isDropHighlighted {
            manager?.handlePlaceholderExternalDragUpdated(screenId: screenId, zoneIndex: zoneIndex)
        }
        return isDropHighlighted ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isAcceptableDragInside = false
        manager?.handlePlaceholderExternalDragExited(screenId: screenId, zoneIndex: zoneIndex)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        isAcceptableDragInside = false
        manager?.handlePlaceholderExternalDragExited(screenId: screenId, zoneIndex: zoneIndex)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        return ExternalDropParser.canAccept(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isAcceptableDragInside = false
        manager?.handlePlaceholderExternalDragExited(screenId: screenId, zoneIndex: zoneIndex)
        return manager?.handlePlaceholderExternalDrop(
            screenId: screenId,
            zoneIndex: zoneIndex,
            draggingInfo: sender
        ) ?? false
    }

    func attachCloseButton(_ button: PlaceholderGlassButton) {
        closeButton = button
        updateButtonStyle()
    }

    func attachSearchPill(_ pill: PlaceholderGlassButton, iconView: NSImageView?) {
        searchPill = pill
        searchPillIconView = iconView
        updateSearchPillLayout()
    }

    /// Colors the border and controls from the overlay appearance. The manager calls this once
    /// the controls are attached; it reruns whenever the appearance changes.
    @objc func applyOverlayAppearance() {
        updateBorderAppearance()
        updateButtonStyle()
        closeButton?.applyCloseButtonGlassStyle()
        searchPill?.applySearchPillGlassStyle()
        searchPillIconView?.contentTintColor = OverlayAppearance.white(0.7)
    }

    private func updateButtonStyle() {
        guard let manager, let closeButton else { return }

        let mode = manager.buttonMode(for: screenId, zoneIndex: zoneIndex)
        let symbol: String
        let baselineOffset: CGFloat
        switch mode {
        case .removeZone:
            symbol = "×"
            baselineOffset = 1.0
        case .underCovers:
            symbol = "⌄"
            baselineOffset = 4.0
        }

        let titleAttributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: OverlayAppearance.white(1),
            .font: NSFont.systemFont(ofSize: 20, weight: .semibold),
            .baselineOffset: baselineOffset
        ]
        let attributedTitle = NSAttributedString(string: symbol, attributes: titleAttributes)
        closeButton.attributedTitle = attributedTitle
        closeButton.attributedAlternateTitle = attributedTitle
    }

    private func updateBorderAppearance() {
        guard let layer = layer else { return }
        if isDropHighlighted {
            layer.borderWidth = 2.5
            layer.borderColor = highlightedBorderColor
        } else if isTargeted {
            layer.borderWidth = 3.5
            layer.borderColor = targetedBorderColor
        } else {
            layer.borderWidth = 1.5
            layer.borderColor = normalBorderColor
        }
    }

    /// Flashes a vivid highlight-colored border that animates to the resting state, providing
    /// immediate visual feedback for a gesture-modifier click.
    func flashBorder() {
        guard let layer = layer else { return }
        let restingColor = isTargeted ? targetedBorderColor : normalBorderColor
        let restingWidth: CGFloat = isTargeted ? 3.5 : 1.5

        let colorAnim = CABasicAnimation(keyPath: "borderColor")
        colorAnim.fromValue = ZoneFlashStyle.color.cgColor
        colorAnim.toValue = restingColor
        colorAnim.duration = ZoneFlashStyle.duration
        colorAnim.timingFunction = ZoneFlashStyle.timing
        layer.add(colorAnim, forKey: "borderColorFlash")

        let widthAnim = CABasicAnimation(keyPath: "borderWidth")
        widthAnim.fromValue = ZoneFlashStyle.borderWidth
        widthAnim.toValue = restingWidth
        widthAnim.duration = ZoneFlashStyle.duration
        widthAnim.timingFunction = ZoneFlashStyle.timing
        layer.add(widthAnim, forKey: "borderWidthFlash")
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        updateSearchPillLayout()
    }

    private func updateSearchPillLayout() {
        guard let searchPill else { return }

        let pillHeight = searchPill.frame.height
        let desiredPillWidth: CGFloat = 180
        let edgePadding: CGFloat = 16
        let closeButtonGap: CGFloat = 2

        let boundsWidth = bounds.width
        let leftClearance = max(edgePadding, (closeButton?.frame.maxX ?? edgePadding) + closeButtonGap)

        let maxWidthByEdges = max(0, boundsWidth - 2 * edgePadding)
        let maxWidthCenteredByCloseButton = max(0, boundsWidth - 2 * leftClearance)
        let maxCenteredWidth = min(desiredPillWidth, maxWidthByEdges, maxWidthCenteredByCloseButton)

        let pillWidth: CGFloat
        let pillX: CGFloat
        if maxCenteredWidth > 0 {
            pillWidth = maxCenteredWidth
            pillX = (boundsWidth - pillWidth) / 2
        } else {
            let availableWidth = max(0, (boundsWidth - edgePadding) - leftClearance)
            pillWidth = min(desiredPillWidth, availableWidth)
            pillX = leftClearance
        }

        let pillY = closeButton?.frame.origin.y ?? searchPill.frame.origin.y
        searchPill.frame = NSRect(x: pillX, y: pillY, width: pillWidth, height: pillHeight)

        if let layer = searchPill.layer {
            layer.cornerRadius = min(pillHeight / 2, pillWidth / 2)
        }

        if let iconView = searchPillIconView {
            let iconSize = iconView.frame.width
            let iconLeftPadding: CGFloat = 14
            let iconX: CGFloat
            if pillWidth < iconLeftPadding + iconSize {
                iconX = max(0, (pillWidth - iconSize) / 2)
            } else {
                iconX = iconLeftPadding
            }
            iconView.frame.origin.x = iconX
            iconView.frame.origin.y = max(0, (pillHeight - iconSize) / 2)
        }
    }
}
