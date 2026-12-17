/// One page of a tour chapter, laid out top to bottom: its scene, its title, then its text and controls. While it
/// polls, what it shows of macOS stays up to date: its permission banners, and the check marks of its lines (see
/// TourPage.Point.Mark.check).
import AppKit

final class TourPageView: NSView {
    /// The width of a page and its scene in the tour. The README and scripts/build-web-tour.py show animations no
    /// wider.
    static let contentWidth: CGFloat = 580
    private static let titleFont = NSFont.systemFont(ofSize: 20, weight: .semibold)
    private static let bodyFont = NSFont.systemFont(ofSize: 13)
    private static let markFont = NSFont.systemFont(ofSize: 13, weight: .bold)
    /// How far a bulleted line's text stands in from the bullet, and the lines beside a picture from the page's edge.
    static let pointIndent: CGFloat = 14

    /// The page's permission banners, if it has them, for the tour to wire up.
    private(set) var permissionBanners: PermissionBannersView?
    private let width: CGFloat
    private var buttonActions: [() -> Void] = []
    private var toggleSetters: [(Bool) -> Void] = []
    /// The lines whose mark follows whether they are done (see TourPage.Point.Mark.check), with their labels.
    private var checkedPoints: [(point: TourPage.Point, label: NSTextField)] = []
    private var pollingTimer: Timer?

    init(page: TourPage, width: CGFloat = contentWidth) {
        self.width = width
        super.init(frame: .zero)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.widthAnchor.constraint(equalToConstant: width),
        ])

        if let scene = page.scene {
            let sceneView = TourSceneView(scene: scene)
            stack.addArrangedSubview(sceneView)
            sceneView.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            stack.setCustomSpacing(16, after: sceneView)
        }

        stack.addArrangedSubview(Self.titleLabel(page.title))

        var heading: NSView?  // the last block's view, when that block was a heading
        for block in page.blocks {
            let view = makeView(for: block)
            var isHeading = false
            if case .heading = block {
                isHeading = true
                // A part that reads as a page of its own stands apart, under a line across the page.
                let line = NSBox()
                line.boxType = .separator
                if let above = stack.arrangedSubviews.last {
                    stack.setCustomSpacing(28, after: above)
                }
                stack.addArrangedSubview(line)
                line.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
                stack.setCustomSpacing(24, after: line)
            }
            if case .callouts = block, let heading {
                // The lines beside a picture leave room above them for the heading, so the picture starts level
                // with the top of the heading's capitals.
                let font = Self.titleFont
                stack.setCustomSpacing(font.ascender - font.capHeight - heading.fittingSize.height, after: heading)
            }
            heading = isHeading ? view : nil
            stack.addArrangedSubview(view)
            switch block {
            case .button, .toggle, .status, .heading:
                break  // These keep their own width.
            case .paragraph, .points, .tryIt, .note, .callouts, .permissions:
                view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        pollingTimer?.invalidate()
    }

    // MARK: - Polling

    /// macOS posts no notification when a permission or a setting changes, so the page polls while on screen.
    func startPolling() {
        permissionBanners?.startPolling()
        guard !checkedPoints.isEmpty else { return }
        pollingTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateCheckMarks()
        }
        timer.tolerance = 0.5
        pollingTimer = timer
    }

    func stopPolling() {
        permissionBanners?.stopPolling()
        pollingTimer?.invalidate()
        pollingTimer = nil
    }

    private func updateCheckMarks() {
        for (point, label) in checkedPoints {
            let line = Self.line(for: point)
            // Only the mark changes, so the plain text tells whether it did.
            if label.stringValue != line.string {
                label.attributedStringValue = line
            }
        }
    }

    // MARK: - Blocks

    private func makeView(for block: TourPage.Block) -> NSView {
        switch block {
        case .paragraph(let text):
            return Self.makeLabel(Self.styled(text, font: Self.bodyFont), width: width)
        case .points(let points):
            var isChecked = false
            let list = NSStackView(views: points.map { point in
                let label = Self.makeLabel(Self.line(for: point), width: width)
                if case .check = point.mark {
                    checkedPoints.append((point, label))
                    isChecked = true
                }
                return label
            })
            list.orientation = .vertical
            list.alignment = .leading
            list.spacing = 6
            if isChecked {
                let legend = Self.makeLabel(Self.legend, width: width)
                list.insertArrangedSubview(legend, at: 0)
                list.setCustomSpacing(10, after: legend)
            }
            return list
        case .tryIt(let text):
            return TintedBoxView(lead: "Try it:", text: text, leadColor: .controlAccentColor, tint: .controlAccentColor, width: width)
        case .note(let lead, let text):
            return TintedBoxView(lead: lead, text: text, leadColor: .labelColor, tint: .systemOrange, width: width)
        case .heading(let text):
            return Self.titleLabel(text)
        case .callouts(let lines, let picture):
            return TourCalloutsView(lines: lines, picture: picture, width: width)
        case .permissions:
            let banners = PermissionBannersView()
            permissionBanners = banners
            return banners
        case .toggle(let title, let isOn, let set):
            let checkbox = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggleChanged(_:)))
            checkbox.state = isOn() ? .on : .off
            checkbox.tag = toggleSetters.count
            toggleSetters.append(set)
            return checkbox
        case .status(let text, let symbol, let color):
            let badge = PreferenceStatusBadge()
            badge.update(title: text, symbol: symbol, color: color)
            return badge
        case .button(let title, let action):
            let button = NSButton(title: title, target: self, action: #selector(buttonPressed(_:)))
            button.bezelStyle = .rounded
            button.tag = buttonActions.count
            buttonActions.append(action)
            return button
        }
    }

    /// A title: the page's, or a heading's.
    private static func titleLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = titleFont
        return label
    }

    /// A line of a list: its mark (see TourPage.Point.Mark), then the lead in bold and the text, wrapping in line with
    /// the lead.
    private static func line(for point: TourPage.Point) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.headIndent = pointIndent
        paragraph.tabStops = [NSTextTab(textAlignment: .left, location: pointIndent)]
        let start: NSAttributedString
        switch point.mark {
        case .bullet: start = NSAttributedString(string: "•", attributes: [.font: bodyFont])
        case .cross: start = mark(isDone: false, font: markFont)
        case .check(let isDone): start = mark(isDone: isDone(), font: markFont)
        }
        let line = NSMutableAttributedString(attributedString: start)
        line.append(NSAttributedString(string: "\t", attributes: [.font: bodyFont]))
        line.append(leadIn(point.lead, to: point.text))
        line.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: line.length))
        return line
    }

    /// A green check mark for a line that is done, or a red cross for one that is not.
    private static func mark(isDone: Bool, font: NSFont) -> NSAttributedString {
        NSAttributedString(string: isDone ? "✓" : "✗", attributes: [
            .font: font, .foregroundColor: isDone ? NSColor.systemGreen : NSColor.systemRed,
        ])
    }

    /// Above a list whose lines have check marks (see TourPage.Point.Mark.check): what the two marks mean.
    private static let legend: NSAttributedString = {
        let legend = NSMutableAttributedString()
        for (isDone, meaning) in [(true, " Set     "), (false, " Not set")] {
            legend.append(mark(isDone: isDone, font: NSFont.systemFont(ofSize: 11, weight: .bold)))
            legend.append(NSAttributedString(string: meaning, attributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        return legend
    }()

    /// `lead` in bold, then `text`.
    static func leadIn(_ lead: String, to text: String, color: NSColor = .labelColor) -> NSAttributedString {
        let line = NSMutableAttributedString(
            attributedString: styled(lead, font: NSFont.systemFont(ofSize: bodyFont.pointSize, weight: .semibold), color: color))
        line.append(styled(" " + text, font: bodyFont))
        return line
    }

    /// `text` in `font` and `color`, with the keys marked in it (see TourPage.keys) in the accent color, so they
    /// stand out from the words around them. A path such as Preferences > Shortcuts stays on one line.
    private static func styled(_ text: String, font: NSFont, color: NSColor = .labelColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var run = "", inKeys = false
        func endRun() {
            result.append(NSAttributedString(string: run, attributes: [
                .font: font, .foregroundColor: inKeys ? NSColor.controlAccentColor : color,
            ]))
            run = ""
        }
        for character in text.replacingOccurrences(of: " > ", with: "\u{00A0}>\u{00A0}") {
            if character == TourPage.keysStart || character == TourPage.keysEnd {
                endRun()
                inKeys = character == TourPage.keysStart
            } else {
                run.append(character)
            }
        }
        endRun()
        return result
    }

    static func makeLabel(_ text: NSAttributedString, width: CGFloat) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "")
        label.attributedStringValue = text
        label.isSelectable = false
        label.preferredMaxLayoutWidth = width
        return label
    }

    @objc private func buttonPressed(_ sender: NSButton) {
        buttonActions[sender.tag]()
    }

    @objc private func toggleChanged(_ sender: NSButton) {
        toggleSetters[sender.tag](sender.state == .on)
    }
}

/// Text set off on a tint, its lead in bold: a "Try it" line, or a note.
private final class TintedBoxView: NSView {
    private static let inset = NSSize(width: 10, height: 7)
    private let tint: NSColor

    init(lead: String, text: String, leadColor: NSColor, tint: NSColor, width: CGFloat) {
        self.tint = tint
        super.init(frame: .zero)
        let label = TourPageView.makeLabel(
            TourPageView.leadIn(lead, to: text, color: leadColor), width: width - Self.inset.width * 2)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: Self.inset.height),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.inset.height),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset.width),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.inset.width),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        tint.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
}
