/// Lines of a tour page beside a picture, each opening with a lead in bold. Each line sits level with the place in
/// the picture that the picture's file marks for it (see TourSceneView.marks), and an arrow runs from the line to
/// that place.
import AppKit

final class TourCalloutsView: NSView {
    private static let pictureWidth: CGFloat = 210
    /// The space between the lines and the picture, which the arrows cross.
    private static let gap: CGFloat = 20

    private let pictureView: TourSceneView
    private let arrows = ArrowsView()
    /// Each line, with how far its text runs and the place in the picture it points at.
    private var callouts: [(label: NSTextField, textWidth: CGFloat, mark: CGPoint)] = []

    /// `picture` names a file in Resources/Tour, without its extension.
    init(lines: [TourPage.Point], picture: String, width: CGFloat) {
        pictureView = TourSceneView(scene: picture)
        super.init(frame: .zero)
        // The lines stand in from the left as far as the text of a bulleted line does, so the two line up on a
        // page, and the picture as far from the right.
        let indent = TourPageView.pointIndent
        pictureView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pictureView)
        NSLayoutConstraint.activate([
            pictureView.topAnchor.constraint(equalTo: topAnchor),
            pictureView.bottomAnchor.constraint(equalTo: bottomAnchor),
            pictureView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -indent),
            pictureView.widthAnchor.constraint(equalToConstant: Self.pictureWidth),
        ])

        var marks = TourSceneView.marks(of: picture)
        if marks.count != lines.count {
            Logger.error("Tour picture \(picture) marks \(marks.count) places for \(lines.count) lines")
            marks = []  // The lines then spread evenly beside the picture, with no arrows.
        }
        let textWidth = width - indent - Self.gap - Self.pictureWidth - indent
        for (index, line) in lines.enumerated() {
            let label = TourPageView.makeLabel(TourPageView.leadIn(line.lead, to: line.text), width: textWidth)
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            // The guide runs from the picture's top down to the line's level.
            let level = marks.isEmpty ? CGFloat(index + 1) / CGFloat(lines.count + 1) : marks[index].y
            let guide = NSLayoutGuide()
            addLayoutGuide(guide)
            NSLayoutConstraint.activate([
                guide.topAnchor.constraint(equalTo: pictureView.topAnchor),
                guide.heightAnchor.constraint(equalTo: pictureView.heightAnchor, multiplier: level),
                label.centerYAnchor.constraint(equalTo: guide.bottomAnchor),
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: indent),
                label.widthAnchor.constraint(equalToConstant: textWidth),
            ])
            if !marks.isEmpty {
                let runs = label.attributedStringValue.boundingRect(
                    with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading]).width
                callouts.append((label, runs, marks[index]))
            }
        }

        // Over the picture, so that the arrows reach into it.
        arrows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(arrows)
        NSLayoutConstraint.activate([
            arrows.topAnchor.constraint(equalTo: topAnchor),
            arrows.bottomAnchor.constraint(equalTo: bottomAnchor),
            arrows.leadingAnchor.constraint(equalTo: leadingAnchor),
            arrows.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let picture = pictureView.frame
        arrows.arrows = callouts.map { callout in
            let level = callout.label.frame.midY
            return (NSPoint(x: callout.label.frame.minX + callout.textWidth + 8, y: level),
                    NSPoint(x: picture.minX + callout.mark.x * picture.width, y: level))
        }
    }
}

/// Arrows from left to right, in the accent color. They take no clicks.
private final class ArrowsView: NSView {
    var arrows: [(from: NSPoint, to: NSPoint)] = [] {
        didSet { needsDisplay = true }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.set()
        for (from, to) in arrows {
            let shaft = NSBezierPath()
            shaft.lineWidth = 1.5
            shaft.move(to: from)
            shaft.line(to: NSPoint(x: to.x - 6, y: to.y))
            shaft.stroke()
            let head = NSBezierPath()
            head.move(to: to)
            head.line(to: NSPoint(x: to.x - 8, y: to.y + 4))
            head.line(to: NSPoint(x: to.x - 8, y: to.y - 4))
            head.close()
            head.fill()
        }
    }
}
