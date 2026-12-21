/// One page of a tour chapter: its title, the scene it shows, and its text and controls.
import AppKit

struct TourPage {
    /// One line of a list. `lead` opens it in bold: what the line is about, or what to press.
    struct Point {
        /// What the line starts with.
        enum Mark {
            case bullet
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
        /// A permission's status and a button to open its System Settings pane.
        case permission(PermissionBannersView.Permission)
        /// A checkbox for a setting: `isOn` reads it when the page is shown, and `set` stores a change.
        case toggle(title: String, isOn: () -> Bool, set: (Bool) -> Void)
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

    /// A restart while granting permission should return to this page.
    var permission: PermissionBannersView.Permission? {
        for case .permission(let permission) in blocks {
            return permission
        }
        return nil
    }
}
