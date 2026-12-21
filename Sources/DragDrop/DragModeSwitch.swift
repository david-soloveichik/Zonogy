/// Whether a window drag's mode is switched from the one it started in: a tiled window's drag to
/// floating mode, which moves the window into the floating zone, and a floating window's to tiling
/// mode, which can drop it onto an occupied zone. Each tap of the gesture modifiers while the drag
/// lasts switches it (see `GestureModifierTaps`), so a switched drag needs no keys held.
import ApplicationServices
import Foundation

final class DragModeSwitch {
    private(set) var isSwitched = false
    private var taps: GestureModifierTaps
    private let onSwitch: () -> Void
    private var eventTap: EventTapController?

    /// Starts watching the keyboard as a drag begins. `onSwitch` follows each switch.
    init(onSwitch: @escaping () -> Void) {
        let modifiers = ModifierCombinationPreferences.mouseGestures.modifiers.cgEventFlags
        taps = GestureModifierTaps(heldAtStart: CGEventSource.flagsState(.combinedSessionState).contains(modifiers))
        self.onSwitch = onSwitch
        // Keys and modifier changes arrive in one stream, so a key pressed with the modifiers is seen
        // before they are released. The keyboard tap thread keeps keystrokes from waiting on the
        // main thread, where the taps are counted, in order with the other taps' input.
        eventTap = EventTapController(
            name: "Drag mode",
            events: [.flagsChanged, .keyDown],
            runLoop: EventTapThread.keyboard.runLoop
        ) { [weak self] type, event in
            let held = event.flags.contains(modifiers)
            MainRunLoop.perform {
                self?.note(type, modifiersHeld: held)
            }
            return .pass
        }
        eventTap?.start()
    }

    deinit {
        eventTap?.stop()
    }

    private func note(_ type: CGEventType, modifiersHeld: Bool) {
        if type == .keyDown {
            taps.keyPressed()
        } else if taps.modifiersChanged(held: modifiersHeld) {
            isSwitched.toggle()
            onSwitch()
        }
    }
}

/// Taps of the gesture modifiers: pressed and released with no other key pressed in between. A key
/// pressed while they are held makes their press the start of a shortcut instead, such as clearing
/// zones mid-drag. A hold already under way as watching starts is no tap: it grabbed the window, or
/// may have begun a shortcut unseen.
struct GestureModifierTaps {
    private var areHeld: Bool
    /// Whether releasing the modifiers held now would end a tap.
    private var isTapping = false

    /// `heldAtStart`: whether the modifiers are held as watching starts.
    init(heldAtStart: Bool) {
        areHeld = heldAtStart
    }

    /// The modifiers are now all held, or not. Returns whether that ended a tap.
    mutating func modifiersChanged(held: Bool) -> Bool {
        defer { areHeld = held }
        guard held != areHeld else {
            return false
        }
        let endsTap = !held && isTapping
        isTapping = held
        return endsTap
    }

    /// Another key went down.
    mutating func keyPressed() {
        isTapping = false
    }
}
