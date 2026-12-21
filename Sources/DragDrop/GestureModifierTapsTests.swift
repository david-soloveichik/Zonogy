import Foundation

/// Guardrail tests for `GestureModifierTaps`: which presses of the gesture modifiers end in a tap that
/// switches a window drag's mode.
enum GestureModifierTapsTests {
    static func run() {
        /// The taps among `changes`: each true or false a change of the modifiers, nil another key.
        func taps(_ changes: [Bool?], heldAtStart: Bool = false) -> Int {
            var taps = GestureModifierTaps(heldAtStart: heldAtStart)
            return changes.filter { change in
                guard let change else {
                    taps.keyPressed()
                    return false
                }
                return taps.modifiersChanged(held: change)
            }.count
        }

        check(taps([true]) == 0, "a press alone should not switch")
        check(taps([true, false]) == 1, "a press and release with no key between should be a tap")
        check(taps([true, false, false]) == 1, "a repeated release should not be another tap")
        check(taps([true, false, true, false]) == 2, "each of two taps in a row should count")
        check(taps([true, nil, false, true, false]) == 1, "a tap after a shortcut should count")
        check(taps([true, nil, false]) == 0, "modifiers pressed with another key begin a shortcut, not a tap")
        check(taps([nil, true, false]) == 1, "a key before the press should not spoil the tap")
        check(taps([false, true, false], heldAtStart: true) == 1,
              "a hold under way as the drag starts should not be a tap, and the taps after its release should")
        check(taps([true, false], heldAtStart: true) == 0,
              "a hold under way as the drag starts should not become a tap through later reports of it")
        // A Caps Lock mapping that taps the modifiers and then sends a shortcut with them.
        check(taps([true, false, true, nil, false]) == 1, "a tap followed by a shortcut should switch once")
    }
}
