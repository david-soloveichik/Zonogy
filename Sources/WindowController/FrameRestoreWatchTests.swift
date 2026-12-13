import Foundation

/// Returns to the opening or pre-minimize position, size, or whole frame.
enum FrameRestoreWatchTests {
    static func run() {
        // Phone moved back to its opening position 1.06 seconds after capture.
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let original = CGRect(x: 397, y: 41, width: 1493, height: 933)
        let target = CGRect(x: 53, y: 41, width: 722, height: 933)
        let positionOnly = CGRect(origin: original.origin, size: target.size)
        let sizeOnly = CGRect(origin: target.origin, size: original.size)
        let captured = FrameRestoreWatch.watching(original: original, after: .capture, since: start)
        var watch = FrameRestoreWatch.minimized(frame: original)

        func correct(
            _ frame: CGRect,
            from previous: CGRect?,
            tiled: Bool = true,
            userGesture: Bool = false,
            after seconds: TimeInterval = 1.06
        ) -> Bool {
            watch.consumeRestore(
                to: frame, from: previous, requested: target,
                tiled: tiled, userGesture: userGesture, now: start.addingTimeInterval(seconds)
            )
        }

        check(!correct(original, from: target, after: -1), "pre-positioning a minimized window cannot trigger a correction")
        watch.didUnminimize(at: start)
        let unminimized = watch

        for (initial, tiled) in [(captured, true), (unminimized, true), (unminimized, false)] {
            for frame in [positionOnly, sizeOnly, original] {
                watch = initial
                check(!correct(target, from: original, tiled: tiled, after: 0.1), "the requested frame is never a reversal")
                check(correct(frame, from: target, tiled: tiled), "correct a return to \(frame) for \(initial), tiled=\(tiled)")
                check(!correct(frame, from: target, tiled: tiled), "correct only once")

                watch = initial
                check(!correct(frame, from: target, tiled: tiled, userGesture: true), "leave user moves and resizes alone")
                check(!correct(frame, from: frame, tiled: tiled, after: 1.5), "a late notification cannot undo the gesture")

                watch = initial
                check(!correct(frame, from: target, tiled: tiled, after: 2.5), "leave later changes alone")
            }
            watch = initial
            for partial in [positionOnly, sizeOnly] {
                check(!correct(partial, from: original, tiled: tiled), "the intermediate frame between writes is not a reversal")
                check(!correct(partial, from: nil, tiled: tiled), "a partial return needs a confirmed placement")
            }
            check(!correct(positionOnly.offsetBy(dx: 20, dy: 0), from: target, tiled: tiled), "leave unrelated moves alone")
            let otherSize = CGRect(x: original.minX, y: original.minY, width: 900, height: 600)
            check(!correct(otherSize, from: target, tiled: tiled), "the old position with an unrelated size is not a return")
        }

        watch = captured
        check(!correct(original, from: nil), "even a full return needs a confirmed placement after capture")
        check(!correct(original, from: target, tiled: false), "a newly captured floating window moves and resizes freely")
        check(correct(positionOnly.offsetBy(dx: 1, dy: -1), from: target), "allow rounding in the restored position")

        watch = captured
        check(correct(positionOnly, from: target, after: 2.2), "a slower launch is still covered (Phone has taken 1.8 s)")

        watch = unminimized
        check(!correct(original, from: nil, userGesture: true), "a user gesture also takes priority after unminimize")
        check(!correct(original, from: original, after: 1.5), "the full-frame exception must respect a completed drag")

        watch = unminimized
        check(!correct(target, from: original, userGesture: true, after: 0.1), "a held button while the window is at the requested frame")
        check(correct(original, from: nil, after: 0.2), "keeps the watch")
        watch = unminimized
        let userResized = CGRect(x: 100, y: 100, width: 800, height: 600)
        check(!correct(userResized, from: target, userGesture: true, after: 0.5), "a user resize to an unrelated frame is left alone")
        check(!correct(original, from: nil, after: 1.5), "and ends the watch, so a late notification cannot undo the user's change")

        watch = unminimized
        check(correct(original, from: nil, after: 0.2), "Illustrator may restore the entire frame before the target is observed")
        check(!correct(original, from: nil, after: 0.3), "the unminimize exception is also one-shot")
    }
}
