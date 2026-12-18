/// Guardrails for the tiling layer's bookkeeping: which commands a pass sends, and what Dock's answers
/// leave recorded.
enum TilingLayerLedgerTests {
    static func run() {
        do {
            var ledger = TilingLayerLedger()
            check(ledger.needsNormalization, "a new ledger must normalize on its first pass")
            let first = ledger.commands(lowering: [1, 2], normalizing: [1, 2, 3, 4])
            check(first.restore == [3, 4] && first.lower == [1, 2],
                  "a normalizing pass restores every other managed window and lowers the wanted ones")
            for window in [3, 4] {
                _ = ledger.record(.applied, lowering: false, window: window, stillTracked: true)
            }
            ledger.normalized()
            for window in [1, 2] {
                _ = ledger.record(.applied, lowering: true, window: window, stillTracked: true)
            }
            let settled = ledger.commands(lowering: [1, 2], normalizing: nil)
            check(settled.restore.isEmpty && settled.lower.isEmpty && !ledger.needsNormalization,
                  "confirmed changes need no further commands")
            let left = ledger.commands(lowering: [1], normalizing: nil)
            check(left.restore == [2] && left.lower.isEmpty, "a window that leaves the tiling zones is restored")
            ledger.reset()
            check(ledger.possiblyLowered.isEmpty && ledger.needsNormalization, "a newly loaded patch starts over")
        }
        do {
            // An unanswered lowering may have happened: it is sent again while the window should be
            // lowered, and the window is restored once it shouldn't, for example when the option goes off.
            var ledger = TilingLayerLedger()
            check(!ledger.record(.unconfirmed, lowering: true, window: 5, stillTracked: true),
                  "an unanswered command stops an ordinary pass")
            check(ledger.commands(lowering: [5], normalizing: nil).lower == [5], "an unconfirmed lowering is sent again")
            check(ledger.commands(lowering: [], normalizing: nil).restore == [5],
                  "a window whose lowering went unconfirmed is restored")
        }
        for outcome in [DockCommandSocket.Outcome.unconfirmed, .rejected] {
            // A restore that went unanswered, or that Dock refused for a window Zonogy still has, leaves
            // the level unknown: the window is restored again, or lowered again if it should be.
            var ledger = TilingLayerLedger()
            _ = ledger.record(.applied, lowering: true, window: 7, stillTracked: true)
            _ = ledger.record(outcome, lowering: false, window: 7, stillTracked: true)
            check(ledger.commands(lowering: [], normalizing: nil).restore == [7], "an uncertain restore is sent again")
            check(ledger.commands(lowering: [7], normalizing: nil).lower == [7],
                  "an uncertain window that should be lowered is lowered again")
        }
        do {
            var ledger = TilingLayerLedger()
            _ = ledger.record(.applied, lowering: true, window: 8, stillTracked: true)
            check(ledger.record(.rejected, lowering: false, window: 8, stillTracked: false) && ledger.possiblyLowered.isEmpty,
                  "a refused restore of a window that has gone forgets it")
            _ = ledger.record(.applied, lowering: true, window: 9, stillTracked: true)
            check(!ledger.record(.notSent, lowering: false, window: 9, stillTracked: true) && ledger.possiblyLowered == [9],
                  "a command never sent changes nothing")
            _ = ledger.record(.rejected, lowering: true, window: 10, stillTracked: true)
            check(!ledger.possiblyLowered.contains(10), "a refused lowering leaves a window Zonogy still has as it was")
        }
    }
}
