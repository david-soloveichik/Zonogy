import CoreGraphics

/// Lightweight runtime assertions for Sticky Resize tiled-frame selection.
enum StickyResizeFramePolicyTests {
    static func run() {
        let zoneFrame = CGRect(x: 8, y: 8, width: 952, height: 1064)
        let rememberedSize = CGSize(width: 1200, height: 900)

        let inactive = StickyResizeFramePolicy.nonRevealedFrame(
            zoneFrame: zoneFrame,
            rememberedSize: rememberedSize,
            stickyResizeEnabled: true,
            isActive: false
        )
        check(inactive.frame == zoneFrame, "inactive windows should stay at the zone frame")
        check(!inactive.usesRememberedSize, "inactive windows should not use the remembered size")

        let disabled = StickyResizeFramePolicy.nonRevealedFrame(
            zoneFrame: zoneFrame,
            rememberedSize: rememberedSize,
            stickyResizeEnabled: false,
            isActive: true
        )
        check(disabled.frame == zoneFrame, "Sticky Resize disabled should use the zone frame")
        check(!disabled.usesRememberedSize, "Sticky Resize disabled should ignore remembered sizes")

        let active = StickyResizeFramePolicy.nonRevealedFrame(
            zoneFrame: zoneFrame,
            rememberedSize: rememberedSize,
            stickyResizeEnabled: true,
            isActive: true
        )
        check(active.frame.origin == zoneFrame.origin, "remembered active frame should stay anchored to the zone origin")
        check(active.frame.size == rememberedSize, "remembered active frame should use the remembered size")
        check(active.usesRememberedSize, "active Sticky Resize windows should report remembered-size usage")

        let invalidRememberedSize = StickyResizeFramePolicy.nonRevealedFrame(
            zoneFrame: zoneFrame,
            rememberedSize: CGSize(width: 0, height: 500),
            stickyResizeEnabled: true,
            isActive: true
        )
        check(
            invalidRememberedSize.frame == zoneFrame,
            "invalid remembered sizes should fall back to the zone frame"
        )
    }
}
