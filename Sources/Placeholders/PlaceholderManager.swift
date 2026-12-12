/// Creates placeholder windows and routes their controls and drag events to the delegate.
import Foundation
import AppKit
import QuartzCore

/// Delegate protocol for placeholder UI events.
protocol PlaceholderManagerDelegate: AnyObject {
    /// Called when a placeholder window is activated (clicked or double-clicked).
    func placeholderActivated(screenId: CGDirectDisplayID, zoneIndex: Int, isDoubleClick: Bool)

    /// Called when the close/put-away button is clicked.
    func placeholderCloseRequested(screenId: CGDirectDisplayID, zoneIndex: Int)

    /// Called when the search pill is clicked (opens Launcher).
    func placeholderSearchPillClicked(screenId: CGDirectDisplayID, zoneIndex: Int)

    /// Called after a placeholder finishes handling a left mouse-up. The click has raised the
    /// placeholder's panel by then, possibly over another window.
    func placeholderPressEnded()

    /// Called when external content (files/URLs) is dropped on a placeholder.
    func placeholderReceivedExternalDrop(
        screenId: CGDirectDisplayID,
        zoneIndex: Int,
        items: [ExternalDropItem]
    )

    /// Called when an external drag enters a placeholder.
    func placeholderExternalDragEntered(screenId: CGDirectDisplayID, zoneIndex: Int)

    /// Called when an external drag moves within a placeholder.
    func placeholderExternalDragUpdated(screenId: CGDirectDisplayID, zoneIndex: Int)

    /// Called when an external drag leaves a placeholder or completes.
    func placeholderExternalDragExited(screenId: CGDirectDisplayID, zoneIndex: Int)

    /// Returns the button mode (remove zone vs UnderCovers) for a placeholder.
    func placeholderButtonMode(screenId: CGDirectDisplayID, zoneIndex: Int) -> PlaceholderButtonMode
}

/// Window corner radius matching the current macOS version.
/// macOS 27 unified window corners at 16pt; Tahoe (26) is approximated at 24pt; earlier versions use 12pt.
let windowCornerRadius: CGFloat = {
    switch ProcessInfo.processInfo.operatingSystemVersion.majorVersion {
    case 27...: return 16
    case 26: return 24
    default: return 12
    }
}()

/// Creates and manages the UI for placeholder windows.
/// Placeholders are visual representations of empty tiling zones.
final class PlaceholderManager {
    weak var delegate: PlaceholderManagerDelegate?

    init() {}

    /// Create a placeholder window for an empty zone.
    /// The returned PlaceholderWindow has no windowId - it is owned directly by the caller.
    func createPlaceholder(
        frame: CGRect,
        zoneIndex: Int,
        on screen: ScreenDescriptor
    ) -> PlaceholderWindow {
        let cocoaFrame = screen.screenToCocoa(frame)

        let panel = PlaceholderPanel(
            contentRect: cocoaFrame,
            styleMask: [.titled, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.styleMask.insert(.fullSizeContentView)
        panel.isReleasedWhenClosed = false
        panel.level = .normal
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = false
        panel.isMovable = false
        panel.minSize = NSSize(width: 120, height: 120)
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.onLeftPressEnded = { [weak self] in
            self?.delegate?.placeholderPressEnded()
        }

        // Create content view with placeholder UI
        let contentView = PlaceholderContentView(
            frame: NSRect(origin: .zero, size: frame.size),
            manager: self,
            screenId: screen.displayId,
            zoneIndex: zoneIndex
        )
        if let layer = contentView.layer {
            applyPanelGlassStyle(to: layer)
        }

        // Create close/put-away button
        let buttonSize: CGFloat = 36
        let closeButton = PlaceholderGlassButton(title: "×", target: self, action: #selector(handlePlaceholderClose(_:)))
        closeButton.frame = NSRect(x: 16, y: max(frame.height - buttonSize - 16, 16), width: buttonSize, height: buttonSize)
        closeButton.setButtonType(.momentaryChange)
        closeButton.bezelStyle = .shadowlessSquare
        closeButton.isBordered = false
        closeButton.focusRingType = .none
        closeButton.wantsLayer = true
        closeButton.autoresizingMask = [.maxXMargin, .minYMargin]

        contentView.addSubview(closeButton)
        contentView.attachCloseButton(closeButton)

        // Create search pill (opens Launcher on click)
        let pillPreferredWidth: CGFloat = 180
        let pillHeight: CGFloat = buttonSize
        let pillY = closeButton.frame.origin.y
        let iconLeftPadding: CGFloat = 14

        let searchPill = PlaceholderGlassButton(frame: NSRect(x: 0, y: pillY, width: pillPreferredWidth, height: pillHeight))
        searchPill.setButtonType(.momentaryChange)
        searchPill.bezelStyle = .shadowlessSquare
        searchPill.isBordered = false
        searchPill.focusRingType = .none
        searchPill.wantsLayer = true
        searchPill.title = ""
        searchPill.image = nil

        // Add icon as a separate image view
        var iconView: NSImageView?
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        if let icon = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")?
            .withSymbolConfiguration(symbolConfig) {
            let iconSize: CGFloat = 18
            let iconImageView = NSImageView(frame: NSRect(
                x: iconLeftPadding,
                y: (pillHeight - iconSize) / 2,
                width: iconSize,
                height: iconSize
            ))
            iconImageView.image = icon
            iconImageView.imageScaling = .scaleProportionallyUpOrDown
            iconImageView.autoresizingMask = [.maxXMargin, .minYMargin, .maxYMargin]
            searchPill.addSubview(iconImageView)
            iconView = iconImageView
        }

        searchPill.autoresizingMask = [.minYMargin]
        searchPill.target = self
        searchPill.action = #selector(handleSearchPillClick(_:))
        searchPill.sendAction(on: .leftMouseDown)

        contentView.addSubview(searchPill)
        contentView.attachSearchPill(searchPill, iconView: iconView)
        contentView.applyOverlayAppearance()

        panel.contentView = contentView
        contentView.autoresizingMask = [.width, .height]

        let placeholder = PlaceholderWindow(
            panel: panel,
            screenDisplayId: screen.displayId,
            zoneIndex: zoneIndex
        )

        let screenIndex = ScreenContextStore.screenIndex(for: screen.displayId) ?? Int(screen.displayId)
        Logger.debug("Created placeholder for zone \(zoneIndex) on screen \(screenIndex)")

        return placeholder
    }

    private func applyPanelGlassStyle(to layer: CALayer) {
        // The click-catching interior fill lives in the content view's hit-test background
        // layer (see PlaceholderContentView), which can punch pass-through holes over
        // windows stuck behind the placeholder. The root layer only draws the border
        // (styled by the content view's border appearance).
        layer.backgroundColor = NSColor.clear.cgColor
        layer.cornerRadius = windowCornerRadius
        layer.shadowOpacity = 0
        layer.cornerCurve = .continuous
    }

    // MARK: - Button Actions

    @objc private func handlePlaceholderClose(_ sender: NSButton) {
        guard let window = sender.window,
              let contentView = window.contentView as? PlaceholderContentView else {
            Logger.debug("Could not find PlaceholderContentView for close button")
            return
        }

        let screenId = contentView.screenId
        let zoneIndex = contentView.zoneIndex

        let screenIndex = ScreenContextStore.screenIndex(for: screenId) ?? Int(screenId)
        Logger.debug("Placeholder close button clicked for zone \(zoneIndex) on screen \(screenIndex)")
        delegate?.placeholderCloseRequested(screenId: screenId, zoneIndex: zoneIndex)
    }

    @objc private func handleSearchPillClick(_ sender: NSButton) {
        guard let window = sender.window,
              let contentView = window.contentView as? PlaceholderContentView else {
            return
        }
        let screenIndex = ScreenContextStore.screenIndex(for: contentView.screenId) ?? Int(contentView.screenId)
        Logger.debug("Placeholder search pill clicked for zone \(contentView.zoneIndex) on screen \(screenIndex)")
        delegate?.placeholderSearchPillClicked(screenId: contentView.screenId, zoneIndex: contentView.zoneIndex)
    }

    // MARK: - Internal Handlers

    func handlePlaceholderActivation(screenId: CGDirectDisplayID, zoneIndex: Int, isDoubleClick: Bool) {
        let screenIndex = ScreenContextStore.screenIndex(for: screenId) ?? Int(screenId)
        Logger.debug("Placeholder activated for zone \(zoneIndex) on screen \(screenIndex) (doubleClick: \(isDoubleClick))")
        delegate?.placeholderActivated(screenId: screenId, zoneIndex: zoneIndex, isDoubleClick: isDoubleClick)
    }

    func handlePlaceholderExternalDrop(
        screenId: CGDirectDisplayID,
        zoneIndex: Int,
        draggingInfo: NSDraggingInfo
    ) -> Bool {
        guard let payload = ExternalDropParser.payload(from: draggingInfo) else {
            return false
        }
        delegate?.placeholderReceivedExternalDrop(
            screenId: screenId,
            zoneIndex: zoneIndex,
            items: payload.items
        )
        return true
    }

    func handlePlaceholderExternalDragEntered(screenId: CGDirectDisplayID, zoneIndex: Int) {
        delegate?.placeholderExternalDragEntered(screenId: screenId, zoneIndex: zoneIndex)
    }

    func handlePlaceholderExternalDragUpdated(screenId: CGDirectDisplayID, zoneIndex: Int) {
        delegate?.placeholderExternalDragUpdated(screenId: screenId, zoneIndex: zoneIndex)
    }

    func handlePlaceholderExternalDragExited(screenId: CGDirectDisplayID, zoneIndex: Int) {
        delegate?.placeholderExternalDragExited(screenId: screenId, zoneIndex: zoneIndex)
    }

    func buttonMode(for screenId: CGDirectDisplayID, zoneIndex: Int) -> PlaceholderButtonMode {
        delegate?.placeholderButtonMode(screenId: screenId, zoneIndex: zoneIndex) ?? .removeZone
    }
}
