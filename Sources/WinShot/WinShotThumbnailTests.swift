import CoreGraphics
import Foundation

/// Guardrail tests for what a WinShot thumbnail shows: which captured window images it takes, and
/// which windows it draws where.
enum WinShotThumbnailTests {
    static func run() {
        let arranged = CGSize(width: 800, height: 1000)
        func takes(_ width: CGFloat, _ height: CGFloat, arranged: CGSize? = arranged, hasImage: Bool = true) -> Bool {
            WinShotWindowImagePolicy.takes(
                windowSize: CGSize(width: width, height: height),
                arrangedSize: arranged,
                hasImage: hasImage
            )
        }

        // A window captured at its arranged size, or close to it, replaces its image.
        check(takes(800, 1000), "a capture at the arranged size is taken")
        check(takes(870, 1000) && takes(800, 910), "a capture within the tolerance is taken")
        // One resized for the next arrangement keeps the image it has, whichever dimension changed.
        check(!takes(400, 1000), "a window narrowed to half keeps its earlier image")
        check(!takes(800, 500), "a window shortened to half keeps its earlier image")
        check(!takes(900, 1000) && !takes(800, 880), "a capture just past the tolerance is not taken")
        check(!takes(1600, 2000), "a window scaled up in both dimensions keeps its earlier image")
        // Without both sizes known a capture cannot be trusted over an existing image.
        check(!takes(800, 1000, arranged: nil), "a capture of a window with no arranged size is not taken")
        check(!WinShotWindowImagePolicy.takes(windowSize: nil, arrangedSize: arranged, hasImage: true),
              "a capture of a window of unknown size is not taken")
        check(WinShotWindowImagePolicy.isArrangedSize(CGSize(width: 800, height: 1000), arrangedSize: arranged)
              && !WinShotWindowImagePolicy.isArrangedSize(CGSize(width: 448, height: 560), arrangedSize: arranged),
              "a window reported at a fraction of its size (mid-minimize) is not at its arranged size")
        // Any capture beats a blank tile.
        check(takes(400, 500, hasImage: false) && takes(400, 500, arranged: nil, hasImage: false),
              "a window without an image takes any capture")

        func identity(_ windowId: Int) -> WindowIdentity {
            WindowIdentity(
                windowId: windowId,
                externalIdentifier: ExternalWindowIdentifier(pid: 0, cgWindowId: windowId),
                bundleIdentifier: nil,
                windowTitle: nil
            )
        }
        func snapshot(floatingFrame: CGRect?) -> WinShotSnapshot {
            WinShotSnapshot(
                id: UUID(),
                screenId: 0,
                createdAt: Date(timeIntervalSinceReferenceDate: 0),
                supersededAt: nil,
                layoutBounds: CGRect(x: 0, y: 0, width: 2000, height: 1000),
                zoneCount: 3,
                zoneFrames: [
                    1: CGRect(x: 0, y: 0, width: 1000, height: 1000),
                    2: CGRect(x: 1000, y: 0, width: 1000, height: 500),
                    3: CGRect(x: 1000, y: 500, width: 1000, height: 500),
                ],
                rememberedTiledWindowSizesByZoneIndex: [:],
                zoneAssignments: [3: identity(30), 1: identity(10)],
                floatingZoneOccupant: identity(99),
                floatingZoneFrame: floatingFrame,
                activeWindowId: nil,
                displaySize: CGSize(width: 2000, height: 1000)
            )
        }

        // Tiled windows are drawn in zone order at their zone frames, the floating window last (on
        // top) at its own frame; an empty zone has no window tile.
        let floatingFrame = CGRect(x: 500, y: 250, width: 600, height: 400)
        let tiles = WinShotThumbnailComposer.tiles(in: snapshot(floatingFrame: floatingFrame))
        check(tiles.map(\.windowId) == [10, 30, 99], "tiles follow zone order, floating window last")
        check(tiles.last?.displayRect == floatingFrame, "the floating window is drawn at its own frame")
        check(WinShotThumbnailComposer.tiles(in: snapshot(floatingFrame: nil)).map(\.windowId) == [10, 30],
              "a floating window with no known frame is not drawn")

        // A window's image is kept at the resolution of its tile: twice the tile's canvas size, and
        // the canvas is the display scaled to a fixed height.
        let left = WinShotThumbnailComposer.pixelSize(of: tiles[0], in: snapshot(floatingFrame: floatingFrame))
        let topRight = WinShotThumbnailComposer.pixelSize(of: tiles[1], in: snapshot(floatingFrame: floatingFrame))
        check(left.height > topRight.height * 1.9 && abs(left.width - topRight.width) < 1,
              "a full-height zone keeps about twice the pixel rows of a half-height one")
        check(left.width < 1000 && left.width > 100, "window images are reduced to thumbnail size")
    }
}
