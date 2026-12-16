/// Pure rule for which captured window images a WinShot thumbnail takes.
///
/// A thumbnail shows each window as it looked in the arrangement. A capture can land after the
/// window has already been resized for the next arrangement; such an image would look wrong in the
/// window's old tile, so the window keeps the image it already has.
import CoreGraphics

enum WinShotWindowImagePolicy {
    /// How far a captured window may differ, in width or height, from its size in the arrangement
    /// and still look right in its tile: at most about this fraction is cropped or magnified.
    static let sizeTolerance: CGFloat = 0.10

    /// Whether a window of `windowSize` is at its size in the arrangement, within the tolerance.
    /// - Parameters:
    ///   - windowSize: the window's size when its image was captured, or nil when unknown.
    ///   - arrangedSize: the window's size in the arrangement, or nil when unknown (the window was
    ///     not at its arranged frame when the snapshot was taken, e.g. in full screen).
    static func isArrangedSize(_ windowSize: CGSize?, arrangedSize: CGSize?) -> Bool {
        guard let windowSize, let arrangedSize, arrangedSize.width > 0, arrangedSize.height > 0 else {
            return false
        }
        return abs(windowSize.width - arrangedSize.width) <= arrangedSize.width * sizeTolerance
            && abs(windowSize.height - arrangedSize.height) <= arrangedSize.height * sizeTolerance
    }

    /// Whether a newly captured image of a window replaces the one the thumbnail has of it: only
    /// one captured at the window's arranged size does. Without an image (`hasImage` false), any
    /// capture is better than a blank tile.
    static func takes(windowSize: CGSize?, arrangedSize: CGSize?, hasImage: Bool) -> Bool {
        !hasImage || isArrangedSize(windowSize, arrangedSize: arrangedSize)
    }
}
