/// Which windows may sit in the lower window sub-level for "Keep floating windows above tiled windows",
/// as far as Dock's answers tell, and so which commands a pass sends (AppController+TilingLayer sends
/// them). Pure bookkeeping, so its transitions can be tested.
struct TilingLayerLedger {
    enum Level: Equatable {
        /// Dock confirmed the lowering.
        case lowered
        /// Either level: a lowering or a restore went unanswered, or Dock refused to restore a window
        /// that Zonogy still has.
        case unknown
    }

    private(set) var levels: [Int: Level] = [:]
    /// Whether the next pass that lowers also restores every other window Zonogy manages: a crash or
    /// an earlier session may have left some lowered.
    private(set) var needsNormalization = true

    /// The windows that may be lowered now.
    var possiblyLowered: Set<Int> { Set(levels.keys) }

    /// A newly loaded Dock patch may know nothing of earlier changes.
    mutating func reset() {
        levels.removeAll()
        needsNormalization = true
    }

    /// The windows a pass restores, then lowers, given the windows that should be lowered. A
    /// normalizing pass also restores every other window in `managed`.
    func commands(lowering wanted: Set<Int>, normalizing managed: Set<Int>?) -> (restore: [Int], lower: [Int]) {
        var restore = possiblyLowered.subtracting(wanted)
        if let managed {
            restore.formUnion(managed.subtracting(wanted))
        }
        return (restore.sorted(), wanted.filter { levels[$0] != .lowered }.sorted())
    }

    /// Records Dock's answer to lowering `window`, or to restoring it when not `lowering`. Returns
    /// whether an ordinary pass may go on: a command without a definite answer stops it, so that it
    /// waits once at most. A refusal means the window has gone, and it is forgotten, unless Zonogy
    /// still has it (`stillTracked`): then a refused restore leaves its level unknown, and a refused
    /// lowering leaves it as it was.
    mutating func record(_ outcome: DockCommandSocket.Outcome, lowering: Bool, window: Int, stillTracked: Bool) -> Bool {
        switch outcome {
        case .applied:
            levels[window] = lowering ? .lowered : nil
            return true
        case .unconfirmed:
            levels[window] = .unknown
            return false
        case .notSent:
            return false
        case .rejected:
            if !stillTracked {
                levels[window] = nil
            } else if !lowering {
                levels[window] = .unknown
            }
            return true
        }
    }

    mutating func normalized() {
        needsNormalization = false
    }
}
