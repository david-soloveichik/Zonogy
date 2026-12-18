/// Keeps tiled windows and placeholders in a lower window sub-level while "Keep floating windows above
/// tiled windows" is on, so that floating windows stay above tiled windows whatever brings those
/// forward (see **Floating windows above tiled windows** in SPECIFICATION.md). Only Dock may change
/// another application's sub-level, so the Dock patch's command server makes the changes.
import Foundation

extension AppController {
    internal var isFloatingOnTopEnabledInSettings: Bool {
        ExperimentalPreferencesStore.loadFloatingOnTopEnabled()
    }

    /// Whether tiled windows stay below floating windows now: the option is on, and the Dock patch is
    /// active and takes this version's commands.
    internal var keepsTiledWindowsBelow: Bool {
        isFloatingOnTopEnabledInSettings
            && (instantMinimizeController.takesCommands || DockCommandSocket.usesTestServer)
    }

    /// Lowers the tiled windows and placeholders not lowered yet, and restores windows that left the
    /// tiling zones. It sends nothing when nothing changed, so it runs on every indicator refresh,
    /// which follows every change of zone occupancy (except while a WinShot restore defers it).
    internal func reconcileTilingLayer() {
        guard !isTilingLayerDeferred else { return }
        applyTilingLayer(enabled: keepsTiledWindowsBelow)
    }

    /// Restores every lowered window, so none stays below other windows after quitting, or after the
    /// patch goes.
    internal func shutdownTilingLayer() {
        applyTilingLayer(enabled: false, finalPass: true)
    }

    /// A newly loaded Dock patch may know nothing of earlier changes: lower everything again.
    internal func tilingLayerDockPatchActivated() {
        tilingLayerLoweredWindowIds.removeAll()
        tilingLayerUnconfirmedWindowIds.removeAll()
        tilingLayerNeedsNormalization = true
        reconcileTilingLayer()
    }

    private func applyTilingLayer(enabled: Bool, finalPass: Bool = false) {
        let lowered = enabled ? tilingLayerWindowNumbers() : []
        var restore = tilingLayerLoweredWindowIds.union(tilingLayerUnconfirmedWindowIds).subtracting(lowered)
        // Once per activation, every other managed window returns to the normal sub-level: a crash or
        // an earlier session may have left some lowered.
        let normalize = enabled && tilingLayerNeedsNormalization
        if normalize {
            restore.formUnion(windowController.allWindows.map(\.backing.cgWindowId))
            restore.subtract(lowered)
        }
        let lower = lowered.subtracting(tilingLayerLoweredWindowIds)
        guard !restore.isEmpty || !lower.isEmpty else { return }

        // A command without a definite answer stops an ordinary pass (one wait at most), and the next
        // pass sends it again. A window whose lowering or restoring went unconfirmed may be at either
        // level: it is restored like a lowered one, and lowered again while it should be. The final
        // pass goes on past an unconfirmed command, since no pass follows it. A rejected command means
        // the window has gone.
        for number in restore {
            switch DockCommandSocket.setSubLevel(0, ofWindow: number) {
            case .notSent:
                return
            case .unconfirmed:
                tilingLayerLoweredWindowIds.remove(number)
                tilingLayerUnconfirmedWindowIds.insert(number)
                if !finalPass { return }
            case .applied, .rejected:
                tilingLayerLoweredWindowIds.remove(number)
                tilingLayerUnconfirmedWindowIds.remove(number)
            }
        }
        if normalize {
            tilingLayerNeedsNormalization = false
        }
        for number in lower {
            switch DockCommandSocket.setSubLevel(DockCommandSocket.belowSubLevel, ofWindow: number) {
            case .notSent:
                return
            case .unconfirmed:
                tilingLayerUnconfirmedWindowIds.insert(number)
                return
            case .applied:
                tilingLayerLoweredWindowIds.insert(number)
                tilingLayerUnconfirmedWindowIds.remove(number)
            case .rejected:
                tilingLayerUnconfirmedWindowIds.remove(number)
            }
        }
        Logger.debug("Tiling layer: lowered \(lower.count) and restored \(restore.count) window(s)")
    }

    /// Tiled windows, and placeholders with them: a tiled window that spills over an empty zone
    /// (ActiveFit, Sticky Resize) must still be able to cover that zone's placeholder. A lowered window
    /// on its way to being minimized stays lowered until it is gone, so that a displaced tile does not
    /// show over its replacement meanwhile, even before its zone record catches up. A floating window
    /// never does: its pending minimization may be only an occlusion check.
    private func tilingLayerWindowNumbers() -> Set<Int> {
        var numbers = Set(placeholderCoordinator.allActivePlaceholders().map(\.cgWindowId).filter { $0 > 0 })
        let possiblyLowered = tilingLayerLoweredWindowIds.union(tilingLayerUnconfirmedWindowIds)
        for window in windowController.allWindows
        where !window.isInFloatingZone && possiblyLowered.contains(window.backing.cgWindowId)
            && isAwaitingMinimization(window) {
            numbers.insert(window.backing.cgWindowId)
        }
        for context in screenContexts.values {
            for zone in context.zoneController.allZones {
                if let windowId = zone.occupantWindowId, let managed = windowController.window(withId: windowId) {
                    numbers.insert(managed.backing.cgWindowId)
                }
            }
        }
        return numbers
    }
}
