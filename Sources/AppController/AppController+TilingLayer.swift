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
        isFloatingOnTopEnabledInSettings && instantMinimizeController.takesCommands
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
        tilingLayerLedger.reset()
        reconcileTilingLayer()
    }

    private func applyTilingLayer(enabled: Bool, finalPass: Bool = false) {
        let wanted = enabled ? tilingLayerWindowNumbers() : []
        // Once per activation, every other managed window returns to the normal sub-level: a crash or
        // an earlier session may have left some lowered.
        let normalize = enabled && tilingLayerLedger.needsNormalization
        let (restore, lower) = tilingLayerLedger.commands(
            lowering: wanted,
            normalizing: normalize ? Set(windowController.allWindows.map(\.backing.cgWindowId)) : nil
        )
        // An ordinary pass stops at the first command without a definite answer, and the next pass sends
        // it again (see `TilingLayerLedger`). The final pass goes on to every window, since no pass
        // follows it.
        var restored = 0
        for number in restore {
            let outcome = DockCommandSocket.setSubLevel(0, ofWindow: number)
            restored += outcome == .applied ? 1 : 0
            let goOn = tilingLayerLedger.record(outcome, lowering: false, window: number,
                                                stillTracked: outcome == .rejected && tilingLayerStillHas(number))
            if !goOn && !finalPass { return }
        }
        if normalize {
            tilingLayerLedger.normalized()
        }
        var lowered = 0
        for number in lower {
            let outcome = DockCommandSocket.setSubLevel(DockCommandSocket.belowSubLevel, ofWindow: number)
            lowered += outcome == .applied ? 1 : 0
            guard tilingLayerLedger.record(outcome, lowering: true, window: number,
                                           stillTracked: outcome == .rejected && tilingLayerStillHas(number)) else {
                return
            }
        }
        if !restore.isEmpty || !lower.isEmpty {
            Logger.debug("Tiling layer: lowered \(lowered) and restored \(restored) window(s)")
        }
    }

    /// Whether `number` is still one of Zonogy's windows or placeholders.
    private func tilingLayerStillHas(_ number: Int) -> Bool {
        windowController.allWindows.contains { $0.backing.cgWindowId == number }
            || placeholderCoordinator.allActivePlaceholders().contains { $0.cgWindowId == number }
    }

    /// Tiled windows, and placeholders with them: a tiled window that spills over an empty zone
    /// (ActiveFit, Sticky Resize) must still be able to cover that zone's placeholder. A lowered window
    /// on its way to being minimized stays lowered until it is gone, so that a displaced tile does not
    /// show over its replacement meanwhile, even before its zone record catches up. A floating window
    /// never does: its pending minimization may be only an occlusion check.
    private func tilingLayerWindowNumbers() -> Set<Int> {
        var numbers = Set(placeholderCoordinator.allActivePlaceholders().map(\.cgWindowId).filter { $0 > 0 })
        let possiblyLowered = tilingLayerLedger.possiblyLowered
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
