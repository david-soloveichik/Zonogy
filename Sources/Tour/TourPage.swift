/// One page of a tour chapter: its title, the scene it shows, and its text and controls.
import AppKit

struct TourPage {
    /// One line of a list. `lead` opens it in bold: what the line is about, or what to press.
    struct Point {
        /// What the line starts with.
        enum Mark {
            case bullet
            /// A red cross, for something asked for that is not done.
            case cross
            /// For a line that asks for something, such as a setting: a green check mark while `isDone` and a red
            /// cross while not, following it as it changes. A legend above the list says what the two mean.
            case check(isDone: () -> Bool)
        }

        let lead: String
        let text: String
        var mark: Mark = .bullet
    }

    enum Block {
        case paragraph(String)
        case points([Point])
        /// Something to do right now, on the windows beside the tour.
        case tryIt(String)
        /// Advice for when something goes wrong, set off in orange. `lead` opens it in bold.
        case note(lead: String, text: String)
        /// The title of a part of the page that reads as a page of its own, set like the page's title.
        case heading(String)
        /// Lines beside a picture, each opening with a lead in bold, level with the place in the picture its arrow
        /// points at (see TourCalloutsView). `picture` names a file in Resources/Tour, without its extension. A page
        /// shows one picture at most, this or its scene: one web view plays them (see TourSceneView).
        case callouts([Point], picture: String)
        /// Banners saying whether Accessibility and Screen Recording are granted, each with a button to its settings.
        case permissions
        /// A checkbox for a setting: `isOn` reads it when the page is shown, and `set` stores a change.
        case toggle(title: String, isOn: () -> Bool, set: (Bool) -> Void)
        /// A small capsule saying something is amiss, such as a missing permission: `symbol` (an SF Symbol) in
        /// `color`, then the text. Pages add it only while it applies.
        case status(String, symbol: String, color: NSColor)
        case button(title: String, action: () -> Void)
    }

    let title: String
    /// The animated picture above the text: the name of a file in Resources/Tour, without its extension.
    var scene: String?
    let blocks: [Block]

    /// Marks `keys` in a page's text, which sets them apart from the words around them (see TourPageView).
    static func keys(_ keys: String) -> String {
        "\(keysStart)\(keys)\(keysEnd)"
    }

    /// An action's shortcut in a page's text: its keys, marked, or the action by name while it has none.
    static func shortcutKeys(_ action: KeyboardShortcutPreferences.ShortcutAction) -> String {
        let shortcuts = KeyboardShortcutPreferences.shared
        return shortcuts.shortcut(for: action).map { keys($0.displayString) } ?? shortcuts.keyPhrase(for: action)
    }

    /// The private-use characters around marked keys. They are never shown.
    static let keysStart: Character = "\u{E000}", keysEnd: Character = "\u{E001}"

    /// Whether the page asks for Accessibility, which the pages after it need.
    var asksForAccessibility: Bool {
        blocks.contains {
            if case .permissions = $0 { return true }
            return false
        }
    }
}
