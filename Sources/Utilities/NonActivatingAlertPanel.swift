/// An alert in Zonogy's frosted panel that takes keyboard focus without activating Zonogy.

import AppKit

/// An alert that leaves the frontmost app active, so that app's panels that hide when it is
/// inactive stay shown, and that doesn't block Zonogy while it is open. Return chooses the default
/// button and Escape cancels. One alert shows at a time: showing another cancels the first.
final class NonActivatingAlertPanel: FrostedPanel {
    private static var current: NonActivatingAlertPanel?

    private var completion: ((Bool) -> Void)?

    /// Shows an alert on the display of `frame` (Cocoa coordinates), at its top or bottom,
    /// whichever covers less of `frame`; on the main display when `frame` is nil.
    /// - Parameters:
    ///   - subtitle: A line under the title, in secondary text, such as the app the alert is about.
    ///   - icon: The icon of the app the alert is about, shown badged with Zonogy's; Zonogy's alone
    ///     when nil.
    ///   - action: The default button's title, offered beside Cancel; nil offers only OK.
    ///   - completion: Called once, with whether `action` was chosen.
    static func show(
        title: String,
        subtitle: String?,
        text: String,
        icon: NSImage?,
        accessoryView: NSView?,
        action: String?,
        avoiding frame: CGRect?,
        completion: @escaping (Bool) -> Void
    ) {
        current?.finish(accepted: false)
        let panel = NonActivatingAlertPanel(
            title: title, subtitle: subtitle, text: text, icon: icon, accessoryView: accessoryView, action: action)
        panel.completion = completion
        current = panel
        panel.place(avoiding: frame)
        panel.makeKeyAndOrderFront(nil)
    }

    private init(title: String, subtitle: String?, text: String, icon: NSImage?, accessoryView: NSView?, action: String?) {
        super.init(contentRect: .zero, cornerRadius: 16)
        collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .transient]
        becomesKeyOnlyIfNeeded = false
        isMovable = true
        isMovableByWindowBackground = true

        let contentWidth = accessoryView?.frame.width ?? 360
        let iconView = NSImageView(image: icon.map(Self.badged) ?? NSApp.applicationIconImage)
        iconView.imageScaling = .scaleProportionallyUpOrDown

        let titleLabel = NSTextField(wrappingLabelWithString: title)
        titleLabel.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        var rows: [NSView] = [titleLabel]
        if let subtitle {
            let subtitleLabel = NSTextField(wrappingLabelWithString: subtitle)
            subtitleLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            subtitleLabel.textColor = .secondaryLabelColor
            subtitleLabel.isSelectable = true
            rows.append(subtitleLabel)
        }
        if !text.isEmpty {
            let textLabel = NSTextField(wrappingLabelWithString: text)
            textLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            textLabel.isSelectable = true
            rows.append(textLabel)
        }
        if let accessoryView {
            rows.append(accessoryView)
        }

        let buttons = NSStackView()
        if let action {
            buttons.addView(button("Cancel", #selector(cancelOperation(_:))), in: .trailing)
            buttons.addView(button(action, #selector(chooseAction), isDefault: true), in: .trailing)
        } else {
            buttons.addView(button("OK", #selector(cancelOperation(_:)), isDefault: true), in: .trailing)
        }
        rows.append(buttons)

        let column = NSStackView(views: rows)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        column.setCustomSpacing(16, after: rows[rows.count - 2])
        if subtitle != nil {
            column.setCustomSpacing(2, after: titleLabel)  // The subtitle belongs to the title.
        }
        for row in rows {
            (row as? NSTextField)?.preferredMaxLayoutWidth = contentWidth
            row.widthAnchor.constraint(equalToConstant: contentWidth).isActive = true
        }

        for view in [iconView, column] {
            view.translatesAutoresizingMaskIntoConstraints = false
            visualEffectView.addSubview(view)
        }
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 40),
            iconView.heightAnchor.constraint(equalToConstant: 40),
            iconView.leadingAnchor.constraint(equalTo: visualEffectView.leadingAnchor, constant: 20),
            iconView.topAnchor.constraint(equalTo: visualEffectView.topAnchor, constant: 20),
            column.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 14),
            column.trailingAnchor.constraint(equalTo: visualEffectView.trailingAnchor, constant: -20),
            column.topAnchor.constraint(equalTo: visualEffectView.topAnchor, constant: 20),
            column.bottomAnchor.constraint(equalTo: visualEffectView.bottomAnchor, constant: -20),
        ])
        if let contentView {
            setContentSize(contentView.fittingSize)
        }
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

    @objc private func chooseAction() {
        finish(accepted: true)
    }

    /// Escape, Cancel, and OK.
    override func cancelOperation(_ sender: Any?) {
        finish(accepted: false)
    }

    private func finish(accepted: Bool) {
        guard let completion else {
            return
        }
        self.completion = nil
        orderOut(nil)
        if Self.current === self {
            Self.current = nil
        }
        completion(accepted)
    }
}
