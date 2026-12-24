/// A small button at the right end of a Preferences pane's title that opens what explains the pane's subject: a
/// chapter of the tour, or a page of the documentation.
import AppKit

final class PaneTitleButton: NSButton {
    private let open: () -> Void

    private init(title: String, open: @escaping () -> Void) {
        self.open = open
        super.init(frame: .zero)
        self.title = title
        controlSize = .small
        font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        target = self
        action = #selector(openExplanation)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Opens the tour at `chapter`, and is named after it as the tour's strip names it, so the two always agree.
    static func tour(_ chapter: TourChapter) -> PaneTitleButton {
        let button = PaneTitleButton(title: "\(chapter.title) Tour…") { TourWindowController.shared.show(chapter) }
        // Until Accessibility is granted, the tour opens only its Welcome chapter (see TourWindowController).
        // Granting it restarts Zonogy, so this is read once.
        button.isEnabled = AccessibilityPermission.isGranted
        return button
    }

    /// Opens a page of the documentation, for a pane that the tour has no chapter about.
    static func page(_ url: URL) -> PaneTitleButton {
        let button = PaneTitleButton(title: "Learn More…") { AppLinks.open(url) }
        button.toolTip = url.absoluteString
        return button
    }

    /// Adds `buttons`, in that order, at the right end of `title`, which must already be in `pane`.
    static func place(_ buttons: [PaneTitleButton], besideTitle title: NSView, in pane: NSView) {
        let row = NSStackView(views: buttons)
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(row)
        NSLayoutConstraint.activate([
            row.trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -20),
            row.centerYAnchor.constraint(equalTo: title.centerYAnchor),
        ])
    }

    @objc private func openExplanation() {
        open()
    }
}
