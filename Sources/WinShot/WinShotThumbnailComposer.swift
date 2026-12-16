/// Draws a WinShot snapshot's thumbnail: an abstract picture of the arrangement, with each window's
/// image at its zone position on a blank canvas — no desktop, wallpaper, other apps, or Zonogy chrome.
/// A window the snapshot has no image of is drawn as a flat placeholder block. The canvas itself is
/// left clear for whoever shows the thumbnail to color, so one image suits light and dark appearance.
import AppKit

enum WinShotThumbnailComposer {
    /// A window the thumbnail draws, and where: `displayRect` is in the display's coordinates
    /// (y:0 at the display's top).
    struct Tile {
        let windowId: Int
        let displayRect: CGRect
    }

    /// Height of the thumbnail canvas in points; its width follows the display's proportions.
    private static let canvasHeight: CGFloat = 200
    /// Pixels kept of a window's image per canvas point (the canvas is drawn at 2x).
    private static let pixelsPerCanvasPoint: CGFloat = 2

    // Visual constants (canvas space). The fills are translucent: on the light canvas they show as
    // the light-blue empty zones and light-gray blocks of the desired mockup, on the dark one as slate
    // and dark gray. The medium-blue tile border suits both.
    private static let lightCanvasColor = NSColor(calibratedRed: 0.96, green: 0.96, blue: 0.94, alpha: 1.0)
    private static let darkCanvasColor = NSColor(calibratedRed: 0.13, green: 0.13, blue: 0.12, alpha: 1.0)
    private static let emptyZoneFillColor = NSColor(calibratedRed: 0.34, green: 0.55, blue: 1.0, alpha: 0.145)
    private static let zoneBorderColor = NSColor(calibratedRed: 0.39, green: 0.54, blue: 0.83, alpha: 1.0)
    private static let missingWindowFillColor = NSColor(white: 0.61, alpha: 0.4)
    private static let cornerRadius: CGFloat = 4.0
    private static let borderWidth: CGFloat = 1.5
    private static let tileInset: CGFloat = 2.0  // gap so adjacent tiles read as separate

    /// The windows a snapshot's thumbnail draws, back to front: tiled windows in zone order, then
    /// the floating window at its own frame (left out when that frame is unknown).
    static func tiles(in snapshot: WinShotSnapshot) -> [Tile] {
        var tiles = snapshot.zoneAssignments.sorted { $0.key < $1.key }.compactMap { zoneIndex, identity in
            snapshot.zoneFrames[zoneIndex].map { Tile(windowId: identity.windowId, displayRect: $0) }
        }
        if let floating = snapshot.floatingZoneOccupant, let frame = snapshot.floatingZoneFrame {
            tiles.append(Tile(windowId: floating.windowId, displayRect: frame))
        }
        return tiles
    }

    /// The color to show a thumbnail on in the app's current appearance: a light warm gray, or
    /// graphite in Dark Mode, so the thumbnail reads as a small display.
    static var canvasColor: NSColor {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkCanvasColor : lightCanvasColor
    }

    /// The pixel size a window's image has to cover to fill `tile` in the snapshot's thumbnail.
    static func pixelSize(of tile: Tile, in snapshot: WinShotSnapshot) -> CGSize {
        let size = canvasRect(tile.displayRect, displaySize: snapshot.displaySize).size
        return CGSize(width: size.width * pixelsPerCanvasPoint, height: size.height * pixelsPerCanvasPoint)
    }

    /// Draw the snapshot's thumbnail from the window images it holds. Main thread only.
    static func thumbnail(of snapshot: WinShotSnapshot) -> NSImage? {
        let displaySize = snapshot.displaySize
        guard displaySize.width > 0, displaySize.height > 0 else {
            return nil
        }

        let canvasSize = canvasSize(displaySize: displaySize)
        let image = NSImage(size: canvasSize)
        image.lockFocus()
        defer { image.unlockFocus() }
        NSGraphicsContext.current?.imageInterpolation = .high

        // Empty zones: tinted, bordered tiles.
        for (zoneIndex, frame) in snapshot.zoneFrames where snapshot.zoneAssignments[zoneIndex] == nil {
            let tile = NSBezierPath(
                roundedRect: canvasRect(frame, displaySize: displaySize),
                xRadius: cornerRadius,
                yRadius: cornerRadius
            )
            emptyZoneFillColor.setFill()
            tile.fill()
            strokeBorder(tile)
        }

        for tile in tiles(in: snapshot) {
            draw(snapshot.windowImages[tile.windowId], in: canvasRect(tile.displayRect, displaySize: displaySize))
        }

        return image
    }

    private static func canvasSize(displaySize: CGSize) -> CGSize {
        let scale = canvasHeight / displaySize.height
        return CGSize(width: (displaySize.width * scale).rounded(), height: canvasHeight)
    }

    /// Map a display rect (y:0 at top) to an inset canvas rect (bottom-left origin).
    private static func canvasRect(_ displayRect: CGRect, displaySize: CGSize) -> CGRect {
        guard displaySize.height > 0 else {
            return .zero
        }
        let scale = canvasHeight / displaySize.height
        let height = displayRect.height * scale
        return CGRect(
            x: displayRect.minX * scale,
            y: canvasHeight - displayRect.minY * scale - height,
            width: displayRect.width * scale,
            height: height
        ).insetBy(dx: tileInset, dy: tileInset)
    }

    /// Draw one window's tile into `rect`: its image (aspect-fill, anchored top-left, clipped to the
    /// rounded rect) or a flat placeholder block when there is none — always framed with the zone
    /// border so it matches the empty-zone tiles.
    private static func draw(_ windowImage: CGImage?, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        let tile = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)

        if let windowImage, windowImage.width > 0, windowImage.height > 0 {
            let imageWidth = CGFloat(windowImage.width)
            let imageHeight = CGFloat(windowImage.height)
            // Aspect-fill: scale to cover the rect; anchor the image's top-left to the rect's top-left so
            // the top-left of the window shows and any overflow is cropped (mirrors a window in its zone).
            let fillScale = max(rect.width / imageWidth, rect.height / imageHeight)
            let drawnSize = CGSize(width: imageWidth * fillScale, height: imageHeight * fillScale)
            let drawRect = CGRect(
                x: rect.minX,
                y: rect.maxY - drawnSize.height,
                width: drawnSize.width,
                height: drawnSize.height
            )
            NSGraphicsContext.saveGraphicsState()
            tile.addClip()
            NSImage(cgImage: windowImage, size: NSSize(width: imageWidth, height: imageHeight))
                .draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            // Replace what lies beneath (the floating window covers tiled ones), so the translucent
            // block shows only the canvas through it.
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .copy
            missingWindowFillColor.setFill()
            tile.fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        strokeBorder(tile)
    }

    private static func strokeBorder(_ tile: NSBezierPath) {
        zoneBorderColor.setStroke()
        tile.lineWidth = borderWidth
        tile.stroke()
    }
}
