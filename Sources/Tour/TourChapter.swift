/// The tour's chapters, each a run of pages, listed along the top of the tour window. The Welcome chapter
/// introduces Zonogy on first launch; each of the others covers one topic.
import Foundation

enum TourChapter: String, CaseIterable {
    case welcome
    case mouse
    case keyboard
    case winShot

    /// The chapter's name in the strip, which also names its Preferences button (see TourChapterButton).
    var title: String {
        switch self {
        case .welcome: return "Welcome"
        case .mouse: return "Mouse"
        case .keyboard: return "Keyboard"
        case .winShot: return "WinShot"
        }
    }

    /// The chapter after this one, which Continue opens from this one's last page.
    var next: TourChapter? {
        neighbor(1)
    }

    /// Name the next chapter before the user leaves this one.
    var lastPageButtonTitle: String {
        next.map { "Continue to \($0.title) →" } ?? "Done"
    }

    /// The chapter before this one, which Back opens at its last page from this one's first page.
    var previous: TourChapter? {
        neighbor(-1)
    }

    private func neighbor(_ offset: Int) -> TourChapter? {
        let chapters = Self.allCases
        let index = chapters.firstIndex(of: self)! + offset
        return chapters.indices.contains(index) ? chapters[index] : nil
    }

    /// The chapter's pages name shortcuts by their current bindings, so they are written anew each time a page opens.
    func pages() -> [TourPage] {
        switch self {
        case .welcome: return TourPage.welcomeChapter()
        case .mouse: return TourPage.mouseChapter()
        case .keyboard: return TourPage.keyboardChapter()
        case .winShot: return TourPage.winShotChapter()
        }
    }
}
