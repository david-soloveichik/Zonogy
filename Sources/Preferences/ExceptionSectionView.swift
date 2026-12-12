/// One independently collapsible section in the Exceptions editor. Hiding its row leaves all
/// controls intact, so folding a section never changes what Save will store.
import AppKit

final class ExceptionSectionView: NSGridView {
    private let section: ExceptionOption.Section
    private let disclosure = NSButton()
    private let heading = NSGridView()
    private let countLabel = NSTextField(labelWithString: "")
    private var contentRow: NSGridRow!
    var onToggle: (() -> Void)?

    init(section: ExceptionOption.Section, controls: [NSView], rule: ApplicationExceptionRule) {
        self.section = section
        super.init(frame: .zero)
        columnSpacing = 6
        rowSpacing = 0

        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.pushOnPushOff)
        disclosure.title = ""
        disclosure.target = self
        disclosure.action = #selector(toggle)
        disclosure.setAccessibilityLabel(section.rawValue)

        let title = NSTextField(labelWithString: section.rawValue)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        countLabel.alignment = .right
        let titleRow = NSStackView(views: [title, countLabel])
        titleRow.distribution = .fill
        heading.xPlacement = .fill
        heading.rowSpacing = 2
        heading.addRow(with: [titleRow])
        if section == .compatibility {
            let hint = NSTextField(labelWithString: "For apps whose windows Zonogy doesn’t manage correctly.")
            hint.font = .systemFont(ofSize: 11)
            hint.textColor = .secondaryLabelColor
            heading.addRow(with: [hint])
        }
        heading.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(toggle)))
        addRow(with: [disclosure, heading])
        column(at: 0).width = disclosure.intrinsicContentSize.width
        cell(atColumnIndex: 0, rowIndex: 0).yPlacement = .top
        column(at: 1).xPlacement = .fill

        let body = NSGridView(views: controls.map { [$0] })
        body.xPlacement = .fill
        body.rowSpacing = 7
        contentRow = addRow(with: [NSGridCell.emptyContentView, body])
        contentRow.topPadding = 8
        setExpanded(section.enabledCount(in: rule) > 0)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Edits update the count without overriding the user's choice to open or close a section.
    func updateHeading(for rule: ApplicationExceptionRule, enabled: Bool) {
        disclosure.isEnabled = enabled
        heading.alphaValue = enabled ? 1 : 0.5
        let count = section.enabledCount(in: rule)
        countLabel.stringValue = enabled && count > 0 ? "\(count) enabled" : ""
    }

    @objc private func toggle() {
        guard disclosure.isEnabled else { return }
        setExpanded(contentRow.isHidden)
        onToggle?()
    }

    private func setExpanded(_ expanded: Bool) {
        disclosure.state = expanded ? .on : .off
        contentRow.isHidden = !expanded
    }
}
