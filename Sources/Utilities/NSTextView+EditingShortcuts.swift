/// The standard editing shortcuts for text being edited, which Zonogy has no Edit menu to supply.

import AppKit

extension NSTextView {
    /// The Edit menu commands the text view performs itself, by the letter Command pairs with.
    private static let editingShortcutActions: [String: Selector] = [
        "a": #selector(NSText.selectAll(_:)),
        "x": #selector(NSText.cut(_:)),
        "c": #selector(NSText.copy(_:)),
        "v": #selector(NSText.paste(_:)),
    ]

    /// Performs Select All, Cut, Copy, Paste, Undo, or Redo for Command-A, X, C, V, Z, or
    /// Shift-Command-Z where an Edit menu would have the command enabled (Copy needs a selection,
    /// for one). Returns whether the event is one of these shortcuts, so that a disabled one goes
    /// no further either.
    func performEditingShortcut(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        switch (event.commandLetter, modifiers) {
        case ("z", .command):
            undoTextChange(redo: false)
        case ("z", [.command, .shift]):
            undoTextChange(redo: true)
        case (let letter?, .command):
            guard let action = Self.editingShortcutActions[letter] else { return false }
            if validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: "")) {
                NSApp.sendAction(action, to: self, from: nil)
            }
        default:
            return false
        }
        return true
    }

    /// Undoes or redoes the last text change, if there is one. The undo manager of a SwiftUI text
    /// field's editor changes the text without the text-change notification typing sends, which the
    /// field's binding follows, so this sends it.
    private func undoTextChange(redo: Bool) {
        guard let undoManager, redo ? undoManager.canRedo : undoManager.canUndo else { return }
        if redo {
            undoManager.redo()
        } else {
            undoManager.undo()
        }
        didChangeText()
    }
}
