/// A small button at the right end of a Preferences pane's title that opens the tour at the chapter about the pane.
/// It is named after the chapter as the tour's strip names it, so the two always agree.
import AppKit

final class TourChapterButton: NSButton {
    private let chapter: TourChapter

    init(chapter: TourChapter) {
        self.chapter = chapter
        super.init(frame: .zero)
        title = "\(chapter.title) Tour…"
        controlSize = .small
        font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        target = self
        action = #selector(openChapter)
        // Until Accessibility is granted, the tour opens only its Welcome chapter (see TourWindowController).
        // Granting it restarts Zonogy, so this is read once.
        isEnabled = AccessibilityPermission.isGranted
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Adds the button to `pane` at the right end of `title`, which must already be in `pane`.
    func place(besideTitle title: NSView, in pane: NSView) {
        translatesAutoresizingMaskIntoConstraints = false
        pane.addSubview(self)
        NSLayoutConstraint.activate([
            trailingAnchor.constraint(equalTo: pane.trailingAnchor, constant: -20),
            centerYAnchor.constraint(equalTo: title.centerYAnchor),
        ])
    }

    @objc private func openChapter() {
        TourWindowController.shared.show(chapter)
    }
}
