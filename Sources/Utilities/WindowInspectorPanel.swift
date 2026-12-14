/// The Inspect Frontmost Window panel: a frosted window describing a window, which it outlines in red,
/// and keeping up with it while open.

import AppKit

/// A panel about a window that refreshes itself: twice a second it asks for its content again and
/// shows what changed, so it can follow the frontmost window as the user switches windows or resizes
/// one. It takes keyboard focus without activating Zonogy, so the frontmost app stays active and that
/// app's panels that hide when it is inactive stay shown. Its title bar, transparent over the frosted
/// content, has macOS's traffic lights, so it reads as a window the user can drag; minimize and zoom
/// are disabled. Return chooses the default button and Escape closes the panel. One panel shows at a
/// time.
final class WindowInspectorPanel: NSPanel {
    struct Action {
        let title: String
        let perform: () -> Void
    }

    struct Content {
        var title: String
        /// A line under the title, in secondary text, such as the app the panel is about.
        var subtitle: String?
        var text = ""
        /// Lines below the text, such as the checks made of the window.
        var details: NSAttributedString?
        /// The icon of the app the panel is about, shown badged with Zonogy's; Zonogy's alone when nil.
        var icon: NSImage?
        /// The window's frame (Cocoa coordinates), outlined in red; nil when it isn't on screen.
        var outline: CGRect?
        /// A button at the panel's leading edge.
        var leadingAction: Action?
        /// The default button, offered beside Close.
        var defaultAction: Action?

        /// Whether the panel shows `other` with the same text and buttons.
        fileprivate func readsLike(_ other: Content?) -> Bool {
            guard let other else { return false }
            return title == other.title && subtitle == other.subtitle && text == other.text && details == other.details
                && leadingAction?.title == other.leadingAction?.title && defaultAction?.title == other.defaultAction?.title
        }
    }

    private static let refreshInterval: TimeInterval = 0.5
    private static let contentWidth: CGFloat = 420
    private static let outlineWidth: CGFloat = 4
    private static var current: WindowInspectorPanel?

    private var refresh: () -> Content?
    /// What the panel shows, its actions included.
    private var shown: Content?
    private var timer: Timer?
    private let visualEffectView = NSVisualEffectView()
    private let iconView = NSImageView(image: NSApp.applicationIconImage)
    private let column = NSStackView()
    /// Below the panel and centered on the window's edges, so half of it shows even at a display's
    /// edge or around a window that floats above it.
    private let outlineWindow = BorderOverlayWindow(
        borderColor: .systemRed,
        borderWidth: WindowInspectorPanel.outlineWidth,
        windowLevel: NSWindow.Level(rawValue: NSWindow.Level.modalPanel.rawValue - 1)
    )

    /// Shows the panel, or brings the open one forward, with the content `refresh` returns, and asks
    /// `refresh` again twice a second while the panel is open. When it returns nil, the panel keeps
    /// what it shows. A new panel shows on the display of the outlined window, at its top or bottom,
    /// whichever covers less of the window.
    static func show(refresh: @escaping () -> Content?) {
        if let current {
            current.refresh = refresh
            current.refreshContent()
        } else {
            let panel = WindowInspectorPanel(refresh: refresh)
            current = panel
            panel.refreshContent()
            panel.place(avoiding: panel.shown?.outline)
            panel.timer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak panel] _ in
                panel?.refreshContent()
            }
        }
        current?.makeKeyAndOrderFront(nil)
    }

    /// Moves the open panel and `window` side by side on the panel's display, so neither covers the
    /// other: the panel at the left, level with the top of `window`, which is centered vertically, and
    /// the pair centered. On a display too narrow for both, they overlap only as much as they must.
    static func placeBeside(_ window: NSWindow) {
        guard let current, let visible = current.screen?.visibleFrame else {
            return
        }
        let gap: CGFloat = 20
        let size = window.frame.size
        let left = max(visible.minX, visible.midX - (current.frame.width + gap + size.width) / 2)
        let top = visible.maxY - max(0, (visible.height - size.height) / 2)
        current.setFrameTopLeftPoint(NSPoint(x: left, y: top))
        window.setFrameTopLeftPoint(NSPoint(x: min(left + current.frame.width + gap, visible.maxX - size.width), y: top))
    }

    private init(refresh: @escaping () -> Content?) {
        self.refresh = refresh
        // Without minimize or resize in the style, macOS shows those traffic lights disabled.
        super.init(
            contentRect: .zero,
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        title = "Inspect Frontmost Window"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .popUpMenu  // Above zone overlays and the Dock
        collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .transient]
        becomesKeyOnlyIfNeeded = false
        // Zonogy deactivates as the user leaves Preferences, opened from the panel.
        hidesOnDeactivate = false
        outlineWindow.hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear

        visualEffectView.material = .hudWindow
        visualEffectView.blendingMode = .behindWindow
        visualEffectView.state = .active
        contentView = visualEffectView
        iconView.imageScaling = .scaleProportionallyUpOrDown
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        for view in [iconView, column] {
            view.translatesAutoresizingMaskIntoConstraints = false
            visualEffectView.addSubview(view)
        }
        // The content starts below the title bar. (Its safe area has no inset until the panel shows.)
        let titleBarHeight = NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled]).height
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 40),
            iconView.heightAnchor.constraint(equalToConstant: 40),
            iconView.leadingAnchor.constraint(equalTo: visualEffectView.leadingAnchor, constant: 20),
            iconView.topAnchor.constraint(equalTo: visualEffectView.topAnchor, constant: titleBarHeight),
            column.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 14),
            column.trailingAnchor.constraint(equalTo: visualEffectView.trailingAnchor, constant: -20),
            column.topAnchor.constraint(equalTo: visualEffectView.topAnchor, constant: titleBarHeight),
            column.bottomAnchor.constraint(equalTo: visualEffectView.bottomAnchor, constant: -20),
        ])
    }

    /// Asks for the content and shows what changed.
    private func refreshContent() {
        guard let content = refresh() else {
            return
        }
        if content.icon !== shown?.icon {
            iconView.image = content.icon.map(Self.badged) ?? NSApp.applicationIconImage
        }
        if content.outline != shown?.outline {
            showOutline(content.outline)
        }
        if !content.readsLike(shown) {
            if content.title != shown?.title {
                Logger.debug("Inspect Frontmost Window panel: \(content.title)")
            }
            showText(of: content)
        }
        shown = content
    }

    /// Lays out the content's text and buttons, keeping the panel's top edge where it is.
    private func showText(of content: Content) {
        let titleLabel = NSTextField(wrappingLabelWithString: content.title)
        titleLabel.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        var rows: [NSView] = [titleLabel]
        if let subtitle = content.subtitle {
            let subtitleLabel = NSTextField(wrappingLabelWithString: subtitle)
            subtitleLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            subtitleLabel.textColor = .secondaryLabelColor
            subtitleLabel.isSelectable = true
            rows.append(subtitleLabel)
        }
        if !content.text.isEmpty {
            let textLabel = NSTextField(wrappingLabelWithString: content.text)
            textLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            textLabel.isSelectable = true
            rows.append(textLabel)
        }
        if let details = content.details {
            let detailsLabel = NSTextField(wrappingLabelWithString: "")
            detailsLabel.attributedStringValue = details
            detailsLabel.isSelectable = true
            // Without it, a click shows the text in the label's own font, color and tab stops.
            detailsLabel.allowsEditingTextAttributes = true
            rows.append(detailsLabel)
        }

        let buttons = NSStackView()
        if let action = content.leadingAction {
            buttons.addView(button(action.title, #selector(performLeadingAction)), in: .leading)
        }
        buttons.addView(button("Close", #selector(cancelOperation(_:)), isDefault: content.defaultAction == nil), in: .trailing)
        if let action = content.defaultAction {
            buttons.addView(button(action.title, #selector(performDefaultAction), isDefault: true), in: .trailing)
        }
        rows.append(buttons)

        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for row in rows {
            column.addArrangedSubview(row)
            (row as? NSTextField)?.preferredMaxLayoutWidth = Self.contentWidth
            row.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        }
        column.setCustomSpacing(16, after: rows[rows.count - 2])
        if content.subtitle != nil {
            column.setCustomSpacing(2, after: titleLabel)  // The subtitle belongs to the title.
        }

        guard let size = contentView?.fittingSize else {
            return
        }
        var frame = self.frame
        frame.origin.y = frame.maxY - size.height
        frame.size = size
        // Growing down can't take it below the bottom of the display.
        if let visible = screen?.visibleFrame {
            frame.origin.y = max(frame.origin.y, visible.minY)
        }
        setFrame(frame, display: true)
    }

    private func showOutline(_ frame: CGRect?) {
        guard let frame else {
            outlineWindow.orderOut(nil)
            return
        }
        let inset = -Self.outlineWidth / 2
        outlineWindow.setFrame(frame.insetBy(dx: inset, dy: inset), display: true)
        outlineWindow.orderFrontRegardless()
    }

    /// `icon` with Zonogy's icon in its bottom-right corner, as macOS badges an alert that one app
    /// shows about another.
    private static func badged(_ icon: NSImage) -> NSImage {
        NSImage(size: NSSize(width: 40, height: 40), flipped: false) { rect in
            icon.draw(in: rect)
            NSApp.applicationIconImage.draw(in: NSRect(x: rect.maxX - 20, y: rect.minY, width: 20, height: 20))
            return true
        }
    }

    private func button(_ title: String, _ action: Selector, isDefault: Bool = false) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        if isDefault {
            button.keyEquivalent = "\r"
        }
        return button
    }

    private func place(avoiding frame: CGRect?) {
        func covered(_ rect: NSRect) -> CGFloat {
            guard let frame else { return 0 }
            let overlap = rect.intersection(frame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        // The display that shows the most of `frame`.
        let screen = NSScreen.screens.filter { covered($0.frame) > 0 }.max { covered($0.frame) < covered($1.frame) }
            ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            center()
            return
        }
        let size = self.frame.size
        let margin = visible.height * 0.1
        let top = NSRect(x: visible.midX - size.width / 2, y: visible.maxY - margin - size.height, width: size.width, height: size.height)
        let bottom = NSRect(x: top.minX, y: visible.minY + margin, width: size.width, height: size.height)
        setFrame(covered(top) <= covered(bottom) ? top : bottom, display: false)
    }

    @objc private func performLeadingAction() {
        shown?.leadingAction?.perform()
    }

    /// Runs the default action, then shows its result at once.
    @objc private func performDefaultAction() {
        shown?.defaultAction?.perform()
        refreshContent()
    }

    /// Escape and the Close button.
    override func cancelOperation(_ sender: Any?) {
        close()
    }

    /// Also the close button among the traffic lights.
    override func close() {
        timer?.invalidate()
        outlineWindow.orderOut(nil)
        super.close()
        Self.current = nil
    }
}
