import AppKit

/// Guardrail tests for WinShot chooser window sizing from gap-spaced content, and for the
/// thumbnail tile's proportions.
enum WinShotChooserViewTests {
    static func run() {
        // Snapshots that left the screen at `createdAt`, so their timeline does not depend on the
        // current time (a live snapshot counts as on screen up to the present).
        func snapshot(createdAt: Date) -> WinShotSnapshot {
            WinShotSnapshot(
                id: UUID(),
                screenId: 0,
                createdAt: createdAt,
                supersededAt: createdAt,
                layoutBounds: .zero,
                zoneCount: 1,
                zoneFrames: [:],
                rememberedTiledWindowSizesByZoneIndex: [:],
                zoneAssignments: [:],
                floatingZoneOccupant: nil,
                floatingZoneFrame: nil,
                activeWindowId: nil,
                thumbnail: nil
            )
        }

        let base = Date(timeIntervalSinceReferenceDate: 100_000)
        let imageSize = WinShotThumbnailView.imageSize(forDisplayAspect: 1.6)

        do {
            // A single snapshot still respects the minimum window width.
            let size = WinShotChooserView.preferredWindowSize(
                for: [snapshot(createdAt: base)],
                imageSize: imageSize,
                screenVisibleWidth: 1600
            )
            check(size.width >= 300, "preferred width should respect minimum window width")
        }

        do {
            // Adaptive scaling: a set whose intervals genuinely vary fills the visual range
            // (wider window); a set of near-equal intervals stays tight. Absolute magnitude
            // does not matter — only the spread of intervals within the set does.
            let varied = [
                snapshot(createdAt: base),
                snapshot(createdAt: base.addingTimeInterval(-10)),
                snapshot(createdAt: base.addingTimeInterval(-1_010)),
            ]
            let uniform = [
                snapshot(createdAt: base),
                snapshot(createdAt: base.addingTimeInterval(-40)),
                snapshot(createdAt: base.addingTimeInterval(-80)),
            ]
            let variedSize = WinShotChooserView.preferredWindowSize(for: varied, imageSize: imageSize, screenVisibleWidth: 6000)
            let uniformSize = WinShotChooserView.preferredWindowSize(for: uniform, imageSize: imageSize, screenVisibleWidth: 6000)
            check(variedSize.width > uniformSize.width, "more interval spread should widen the window")
        }

        do {
            // Window width is capped to a fraction of the screen (content scrolls beyond).
            let many = (0..<20).map { snapshot(createdAt: base.addingTimeInterval(Double(-$0) * 86_400)) }
            let narrow = WinShotChooserView.preferredWindowSize(for: many, imageSize: imageSize, screenVisibleWidth: 1280)
            let wide = WinShotChooserView.preferredWindowSize(for: many, imageSize: imageSize, screenVisibleWidth: 1920)
            check(narrow.width <= 1280 * 0.9 + 0.5, "window should not exceed the screen-width cap")
            check(wide.width > narrow.width, "wider screens should allow a wider window")
        }

        do {
            // The image tile takes the display's proportions, so a thumbnail of the display shows
            // whole; extreme shapes are limited (their thumbnails are fitted inside the tile).
            let standard = WinShotThumbnailView.imageSize(forDisplayAspect: 16.0 / 10.0)
            let wide = WinShotThumbnailView.imageSize(forDisplayAspect: 16.0 / 9.0)
            check(abs(standard.width / standard.height - 1.6) < 0.01, "a 16:10 display gets a 16:10 tile")
            check(abs(wide.width / wide.height - 16.0 / 9.0) < 0.01, "a 16:9 display gets a 16:9 tile")
            check(wide.height == standard.height, "tiles keep one height whatever the display's shape")
            let portrait = WinShotThumbnailView.imageSize(forDisplayAspect: 9.0 / 16.0)
            let superWide = WinShotThumbnailView.imageSize(forDisplayAspect: 32.0 / 9.0)
            check(portrait.width > portrait.height * 9.0 / 16.0, "a portrait display's tile is not narrower than the limit")
            check(superWide.width < superWide.height * 32.0 / 9.0, "a very wide display's tile is not wider than the limit")
        }
    }
}
