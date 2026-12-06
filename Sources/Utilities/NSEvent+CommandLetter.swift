/// The letter a key event types with Command held, which Command shortcuts match.

import AppKit

extension NSEvent {
    /// The letter the key gives with Command, as Mac menus match their shortcuts: it follows the
    /// keyboard layout, including layouts that switch to QWERTY while Command is held. Shift and
    /// Caps Lock leave it lowercase.
    var commandLetter: String? {
        characters(byApplyingModifiers: .command)
    }
}
