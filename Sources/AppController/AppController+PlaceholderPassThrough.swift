import Foundation
import AppKit

/// Detects windows stuck behind placeholder windows and desktop icons under them, and punches
/// pass-through holes into the placeholders' click-catching background so both remain clickable.
extension AppController {
    /// Schedule a pass-through refresh for the next runloop turn (coalescing repeated requests).
    /// Event-driven (no polling): requested after full zone syncs (which re-front placeholders),
    /// after focused-window checks (which follow app activation and focused-window
    /// changes), when an observed application creates a window, shortly after a placeholder
    /// press ends (the click raises its panel; see `placeholderPressEnded`), after app
    /// terminations (which can remove windows without any sync), after a managed window
    /// finishes miniaturizing (a minimizing window stays in the on-screen list until its
    /// animation ends, so a refresh during the animation punches a hole over it; programmatic
    /// minimizes suppress the notification's zone-removal sync, leaving that trigger as the
    /// only heal), when the Launcher opens or moves to a new target (to record what it now
    /// covers), when one of Zonogy's content windows appears, moves, resizes, or closes (see
    /// `handleOwnContentWindowChange`), shortly after any
    /// global click while holes are active or the Launcher is open (see
    /// `installPlaceholderPassThroughClickMonitor`), and after debounced Desktop folder or
    /// volume-mount changes (see `DesktopChangeWatchService`). Windows that move,
    /// close, or appear without any such event leave a stale region (or an unyielding
    /// Launcher) until the next trigger — at worst until the next click anywhere, since stale
    /// regions only matter when clicked.
    /// The refresh must not run in the same runloop turn that issues an ordering change:
    /// a same-turn `CGWindowListCopyWindowInfo` would still report the pre-change z-order.
    internal func schedulePlaceholderPassThroughRefresh(reason: String) {
        guard !placeholderPassThroughRefreshScheduled else {
            return
        }
        placeholderPassThroughRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.placeholderPassThroughRefreshScheduled = false
            self.refreshPlaceholderPassThrough(reason: reason)
        }
    }

    /// Take a WindowServer snapshot, let the Launcher yield to unmanaged windows it shows
    /// beneath it (see `AppController+LauncherCoveredWindows`), then recompute the pass-through
    /// regions on every active placeholder from the same snapshot. The refresh triggers are the
    /// events that can put a window there, so the open Launcher keeps the refresh running even
    /// with no placeholder to punch. The Launcher is judged first, while the snapshot is fresh:
    /// its check asks the window server live which window each covered window is attached to,
    /// and a popover that leaves with its minimizing window during the slower hole work would
    /// read as unattached and look like a newcomer.
    private func refreshPlaceholderPassThrough(reason: String) {
        // Desktop events (volume unmounts, folder writes) can arrive around sleep, and the
        // refresh performs synchronous AX calls into Finder, which can hang until the session
        // is ready. Skip entirely; the post-wake recovery's zone syncs reschedule a refresh.
        if shouldIgnoreDueToSleepWake(event: "placeholder-pass-through-refresh") {
            return
        }
        let placeholders = placeholderCoordinator.allActivePlaceholders()
        guard !placeholders.isEmpty || launcherController.isActive else {
            placeholderPassThroughHasHoles = false
            return
        }
        guard let rows = WindowServerWindowList.onScreenWindowRowsFrontToBack() else {
            return
        }
        yieldLauncherToUnmanagedWindows(rows: rows)

        let zonogyPid = getpid()
        let ownContentWindowNumbers = OwnContentWindows.visibleWindowNumbers
        // Icon frames cost a synchronous walk of Finder's hierarchy; skip it when nothing punches.
        let desktopIconFrames = placeholders.isEmpty ? [] : currentDesktopIconFrames()

        var anyHoles = false
        for placeholder in placeholders {
            let holes = PlaceholderPassThroughPolicy.holes(
                placeholderCgWindowId: placeholder.cgWindowId,
                rowsFrontToBack: rows,
                zonogyPid: zonogyPid,
                ownContentWindowNumbers: ownContentWindowNumbers,
                desktopIconFrames: desktopIconFrames
            )
            anyHoles = anyHoles || !holes.isEmpty
            if placeholder.setPassThroughHoles(holes, primaryScreenBounds: primaryScreenBounds) {
                let screenIndex = screenContextStore.loggingIndex(for: placeholder.screenDisplayId)
                Logger.debug(
                    "Placeholder pass-through updated for zone \(placeholder.zoneIndex) on screen \(screenIndex): " +
                        "\(holes.rects.count) hole(s) (reason: \(reason))"
                )
            }
        }
        placeholderPassThroughHasHoles = anyHoles
    }

    /// How long a successful desktop-icon read stays fresh. Icon-frame invalidation is
    /// event-driven — desktop-change notifications (file events including Finder's
    /// icon-position writes, volume mounts, Finder relaunch) and display changes clear
    /// `lastDesktopIconFramesReadTime` — so clicks reuse the cached frames and the
    /// steady-state click re-check does no Finder AX work. Expiry does not itself schedule
    /// a refresh; it only caps how long a later refresh may reuse the cache, bounding the
    /// staleness of any reflow no event catches, which self-heals on the click after the
    /// stale one.
    private static let desktopIconFramesFreshnessSeconds: TimeInterval = 5.0

    /// Desktop icon frames for the current refresh: a fresh read when the cache is stale,
    /// otherwise the cached snapshot. When Finder's hierarchy is transiently unreadable
    /// (mid-relaunch, AX hiccup) the last successful snapshot is kept — otherwise valid
    /// holes would vanish and, if they were the only holes, disable the global click
    /// re-check — and the timestamp is left stale so the next refresh retries.
    private func currentDesktopIconFrames() -> [CGRect] {
        if let readTime = lastDesktopIconFramesReadTime,
           Date().timeIntervalSince(readTime) < Self.desktopIconFramesFreshnessSeconds {
            return lastKnownDesktopIconFrames
        }
        guard let frames = DesktopIconAccessibility.iconFrames() else {
            return lastKnownDesktopIconFrames
        }
        lastKnownDesktopIconFrames = frames
        lastDesktopIconFramesReadTime = Date()
        return frames
    }

    /// While any hole is active, clicks in other apps can change what the hole should cover
    /// (raise the window under it, hit a stale region over the desktop or an already-active
    /// app) without producing any focus or sync event; while the Launcher is open, a window
    /// may have appeared beneath it just as silently. A global mouse-up monitor re-checks
    /// after such clicks; like the placeholder press path, it waits out the window server's
    /// asynchronous click-raise. Icon movement needs no mouse tracking: Finder persists
    /// desktop icon positions at drag-drop time, which `DesktopChangeWatchService` observes.
    /// Installed once at startup; the idle fast path is two boolean tests.
    internal func installPlaceholderPassThroughClickMonitor() {
        guard placeholderPassThroughMouseUpMonitor == nil else {
            return
        }
        placeholderPassThroughMouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp, .otherMouseUp]) { [weak self] _ in
            guard let self, self.placeholderPassThroughHasHoles || self.launcherController.isActive else {
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.schedulePlaceholderPassThroughRefresh(reason: "global-click")
            }
        }
    }
}
