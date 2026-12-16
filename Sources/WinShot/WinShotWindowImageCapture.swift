/// Captures the windows of a WinShot snapshot for its thumbnail, off the main thread: each window
/// individually (via the private SkyLight window-server capture, so minimized windows work too),
/// reduced to the size its thumbnail tile needs. A window caught mid-minimize captures nothing, or
/// is captured while shrinking, so such windows are captured again a few times. Without Screen
/// Recording permission nothing is captured. Results are delivered on the main queue.
import AppKit

enum WinShotWindowImageCapture {
    /// A window to capture, the pixel size its image has to cover in the thumbnail, and the
    /// window's size in the arrangement, if known.
    struct Target {
        let windowId: Int
        let cgWindowId: CGWindowID
        let tilePixelSize: CGSize
        let arrangedSize: CGSize?
    }

    /// A captured window: its image reduced for the thumbnail, and the window's size when it was
    /// captured, or nil if the window server no longer lists the window.
    struct WindowImage {
        let image: CGImage
        let windowSize: CGSize?
    }

    /// Off-main queue for the (synchronous) window-server captures, so they never stall the caller.
    private static let captureQueue = DispatchQueue(label: "com.dsemeas.zonogy.winshot.thumbnail", qos: .utility)

    /// Total capture attempts per request (1 initial + retries). A window captured while it is
    /// being minimized — e.g. one a chooser switch or a new window displaces — returns no image, or
    /// the window server reports it at a fraction of its size, until it settles into its minimized
    /// state. It then captures at full size again, with the content it last showed.
    private static let maxCaptureAttempts = 4
    /// Delay between capture attempts. Attempts land at ~0.0/0.2/0.4/0.6s, so the later retries fall
    /// past the minimize genie (~0.25s). See SPECIFICATION-TIMERS.md.
    private static let captureRetryDelay: TimeInterval = 0.2

    /// Capture each target window. `completion` is invoked on the main queue, exactly once, with the
    /// images by window id; a window that could not be captured after the retries has none, and one
    /// never captured at its arranged size has its first capture.
    static func capture(_ targets: [Target], completion: @escaping ([Int: WindowImage]) -> Void) {
        /// Whether another attempt could do better for a target: it has no capture yet, or one taken
        /// while the window was not at its arranged size (mid-minimize, or resized for good).
        func isUnsettled(_ target: Target, in captured: [Int: WindowImage]) -> Bool {
            guard let image = captured[target.windowId] else {
                return true
            }
            return target.arrangedSize != nil
                && !WinShotWindowImagePolicy.isArrangedSize(image.windowSize, arrangedSize: target.arrangedSize)
        }

        func attemptCapture(_ attempt: Int, _ capturedSoFar: [Int: WindowImage]) {
            var captured = capturedSoFar
            for target in targets where isUnsettled(target, in: captured) {
                guard let image = WindowServerCapture.captureWindowImage(cgWindowId: target.cgWindowId) else {
                    continue
                }
                // Read right after the capture, so an image taken at a new size is not passed off as
                // one taken at the old. (The two reads are separate: an image taken just before a
                // resize can be discarded instead.)
                let cgWindowId = Int(target.cgWindowId)
                let windowSize = WindowServerWindowList.sizes(of: [cgWindowId])[cgWindowId]
                // A retry replaces a window's first capture only with one at its arranged size: a
                // later capture at another size shows the window further into the next arrangement.
                guard captured[target.windowId] == nil
                        || WinShotWindowImagePolicy.isArrangedSize(windowSize, arrangedSize: target.arrangedSize) else {
                    continue
                }
                captured[target.windowId] = WindowImage(
                    image: reduced(image, toCover: target.tilePixelSize),
                    windowSize: windowSize
                )
            }

            let unsettled = targets.filter { isUnsettled($0, in: captured) }
            if !unsettled.isEmpty, attempt < maxCaptureAttempts {
                Logger.debug("WinShot thumbnail: no capture at arranged size for \(describe(unsettled)) (attempt \(attempt)/\(maxCaptureAttempts)); retrying in \(captureRetryDelay)s")
                captureQueue.asyncAfter(deadline: .now() + captureRetryDelay) {
                    attemptCapture(attempt + 1, captured)
                }
                return
            }
            let missing = targets.filter { captured[$0.windowId] == nil }
            if !missing.isEmpty {
                Logger.keep("WinShot thumbnail: capture failed for \(describe(missing)) after \(attempt) attempt(s)")
            }

            DispatchQueue.main.async { completion(captured) }
        }

        captureQueue.async {
            // Capture only with the permission: a process capturing without it was seen to raise a
            // system alert and then block for minutes.
            guard CGPreflightScreenCaptureAccess() else {
                Logger.debug("WinShot thumbnail: Screen Recording permission missing; no windows captured")
                DispatchQueue.main.async { completion([:]) }
                return
            }
            attemptCapture(1, [:])
        }
    }

    private static func describe(_ targets: [Target]) -> String {
        "[" + targets.map { "window \($0.windowId) (cgWindowId \($0.cgWindowId))" }.joined(separator: ", ") + "]"
    }

    /// `image` scaled down (never up) until it just covers `pixelSize`: all the thumbnail draws of it.
    /// A full-size capture is several megabytes, and a snapshot keeps one image per window.
    private static func reduced(_ image: CGImage, toCover pixelSize: CGSize) -> CGImage {
        let scale = max(pixelSize.width / CGFloat(image.width), pixelSize.height / CGFloat(image.height))
        guard scale > 0, scale < 1 else {
            return image
        }
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
            ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: max(1, Int((CGFloat(image.width) * scale).rounded())),
            height: max(1, Int((CGFloat(image.height) * scale).rounded())),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return image
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return context.makeImage() ?? image
    }
}
