import Foundation
import ApplicationServices

/// Lightweight runtime assertions for `AXCall.elementArray(from:)` decoding.
///
/// Uses locally created AX element tokens (no IPC, no Accessibility permissions) to verify
/// the decoder's contract: arrays decode, non-element entries are skipped, and a non-array
/// value reads as nil so callers can tell a malformed value from an empty list.
enum AXElementArrayDecodingTests {
    static func run() {
        let element = AXUIElementCreateApplication(getpid())
        let otherElement = AXUIElementCreateSystemWide()

        let bridged = [element, otherElement] as CFArray
        let decoded = AXCall.elementArray(from: bridged)
        check(decoded?.count == 2, "array of elements should decode both entries (got \(String(describing: decoded?.count)))")

        let mixed = [element as CFTypeRef, "not an element" as CFString] as CFArray
        let mixedDecoded = AXCall.elementArray(from: mixed)
        check(mixedDecoded?.count == 1, "non-element entries should be skipped, not fail decoding (got \(String(describing: mixedDecoded?.count)))")

        let empty = [] as CFArray
        check(AXCall.elementArray(from: empty)?.isEmpty == true, "empty array should decode to an empty list, not nil")

        let nonArray = "not an array" as CFString
        check(AXCall.elementArray(from: nonArray) == nil, "a non-array value should decode to nil (distinguishable from empty)")
    }
}
