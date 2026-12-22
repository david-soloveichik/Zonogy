# Implementation Details

## Window Capture

Zonogy captures an application's windows together when the application launches, becomes active, or is unhidden, at startup, and in the recapture passes after display changes, wake, and an application moving a placed window off its zone's display. Capturing an application also registers for its Accessibility notifications, such as `AXWindowCreated` and `AXFocusedWindowChanged`, through which Zonogy then learns of each new window as it is created or focused. A capture that hits a transient failure is retried (see **AX window-capture retries** in [Retry Mechanisms Tied to Accessibility](#retry-mechanisms-tied-to-accessibility)), and one postponed while its application stopped answering runs once the application answers (see [Applications That Stop Answering](#applications-that-stop-answering)).

The capture triggers above can still miss a new window, or catch it late. When a launching application becomes active, the capture at that moment often finds no window yet: the application creates its window a moment later. And in any application, launching or not, its notifications can arrive late or not at all while it is busy, and a capture they start can fail when the new window is not ready yet. The additional "focused-window check" covers these gaps. It runs when an application becomes active (`NSWorkspace.didActivateApplicationNotification`, which needs no registration with the application) and when its focused window changes (`AXFocusedWindowChanged`), and it keeps asking the application for its focused window until it can classify it or its retries run out (see **focused-window check retries** in [Retry Mechanisms Tied to Accessibility](#retry-mechanisms-tied-to-accessibility)). When it finds a focused window that passes every management rule but is not tracked, Zonogy captures the application's windows again.

## Zone Sync

Conceptually, a sync resets every managed window, on every display, to its zone. A sync moves windows into their zone frames, shows placeholders in empty zones, and refreshes everything else that depends on the layout. Note that Zonogy doesn't poll, and receiving notifications about a window is mostly enough to manage it, but a sync also acts as a backup mechanism to fix any mismatch between what's on screen and our internal state.

**When it runs.** Full syncs follow window placement, minimizing, hiding, and closing; adding, removing, resizing, and clearing zones; dragging, dropping, and moving windows between zones; WinShot restores; display changes and wake, and the recapture passes after them and after an application moves a placed window off its zone's display; full-screen pause starting or ending; layout preference changes; and startup.

**Lighter pass.** While a zone resize bar is dragged, the drag's updates use a lighter pass limited to that display, which moves its windows and placeholders to the in-progress geometry, updates its indicators, and skips the other steps (see **Resizing Zones** in [SPECIFICATION.md](SPECIFICATION.md)).

**What a full pass does,** across all displays, in order:

1. **Prunes destroyed windows** (see [Destroyed Window Detection](#destroyed-window-detection)).
2. **Reconciles occupancy.** Empties tiling zones whose recorded window is no longer tracked. Empties any tiled or floating zone whose window is minimized (without retargeting). Note: this is also a safety net for minimize notifications that Zonogy suppressed (see **Notification suppression** in [Additional Notes](#additional-notes)) or dropped during sleep/wake protection.
3. **Moves each tiling zone's window into its zone frame.** A window in ActiveFit reveal mode, or one the user resized manually, keeps its frame, and the active window may get its remembered Sticky Resize size. Floating-zone windows are not touched (see **Tiling Layout and Spacing**, **ActiveFit**, and **Resizing Managed Windows** in SPECIFICATION.md).
4. **Shows a placeholder in each empty tiling zone and closes those of occupied zones,** except on a display in full-screen pause or UnderCovers mode (see **Placeholders**, **Full-screen pause**, and **UnderCovers Mode** in SPECIFICATION.md).
5. **Promotes each display's floating-zone window** into an overlapping tiling zone on the same display that emptied since the previous pass (see **Promotion to tiling zone** in SPECIFICATION.md).
6. **Refreshes what depends on the layout:** ensures a destination is targeted (repairing the target if its zone or display is gone or in full-screen pause); redraws target highlights, indicators, and zone resize bars; recomputes where placeholders let clicks through; updates an open Launcher or CmdTab; and reports the arrangement to WinShot auto-save (see **Targeting** and **Placeholders** in SPECIFICATION.md, and **Auto-save after every change** in [SPECIFICATION-WINSHOT.md](SPECIFICATION-WINSHOT.md)).

## Destroyed Window Detection

Beyond the self-evident path of app termination (which removes all windows for that PID immediately), Zonogy uses several mechanisms to detect individual window destruction.

Not all applications emit AX destroy notifications (e.g., Find My), so we need to cast a wider net. A missing `(pid, CGWindowID)` in WindowServer (`CGWindowListCopyWindowInfo`) then can be used to confirm destruction.

On the other hand, some applications leave a closed window registered with WindowServer. For windows that WindowServer still lists, Zonogy combines AX notifications with the application's current AX window list to decide whether the window is closed. If the available information is inconclusive, Zonogy preserves the window.

- **Per-PID validation with retry (`ValidationRetryManager`):** After window focus changes within an app, app switches (validates the previous app), app deactivation/hide, and placed native-tab candidates that full sync does not find in WindowServer, runs a PID-scoped check. If no destroyed windows are found but the PID still has managed windows (i.e., AX may be temporarily stale), retries with exponential backoff (≈0.2–3.2 s). This tries to catch window closed as soon as possible so that its zone is emptied and UI updates.

- **Before placing a new window:** Zonogy re-checks previously placed windows of the same application. Specifically, any such window that no longer has a live WindowServer frame is treated as if it had reported `AXUIElementDestroyed` (see [AX destroy notifications for WindowServer-listed windows](#ax-destroy-notifications-for-windowserver-listed-windows)). (WindowServer reacts faster to window close, which is why we use this test.) This catches a window the application just closed (e.g., Keynote's theme chooser giving way to the new document), which then vacates its zone for the new window.

- **Zone sync pruning:** Every full zone sync (not the live-resize pass) checks all managed windows for destruction. Full syncs run after any layout-affecting event (see [Zone Sync](#zone-sync)).

- **Native-tab close-rebind:** When validation confirms that a placed window no longer exists in WindowServer, Zonogy first attempts the native-tab close-rebind (see `SPECIFICATION.md`), keeping the window in its zone if a surviving sibling matches and pruning it only otherwise. The all-window `syncWindowsToZones()` sweep does not pick a sibling from the global `CGWindowListCopyWindowInfo` snapshot, because that snapshot can be transiently incomplete during wake or display changes. Instead, if full sync does not find a placed native-tab candidate in WindowServer, it leaves the window in place and asks for PID-scoped validation, which then runs the normal close-rebind/deferred-prune path.

- **[Native tab merges](SPECIFICATION.md#native-macos-tabs)** leave the dragged tab open in the destination window. Zonogy therefore discards the source window's record without [deferred pruning](#deferred-pruning). A focus change can arrive before the final move or resize notification, so Zonogy also checks for a merge when it captures the focused or main window shortly after a move.

### Deferred Pruning

Once Zonogy confirms that a window is gone, it frees the zone immediately but keeps the window's `windowId`, zone, frame and recency info in case the window reappears. We call this deferred pruning. When the application quits, Zonogy discards all records for that process.

- **Recovery:** If the same `(pid, CGWindowID)` reappears during a subsequent capture pass, the window is restored with its original `windowId` and recency timestamp, and placed back into its original zone (if that zone is still empty) or through the normal placement pipeline otherwise. For a floating zone, if the window reappeared at another position or size, or on a different display, it goes through the normal placement pipeline instead. (Zoom, for example, turns its pre-meeting window into the meeting window at the previous meeting window's frame.)
  Exception: if the floating zone window reappeared filling the display (as happens with Zoom), Zonogy treats this as the application having resized it, so the display collapses to one zone holding it (see **Adding and Removing Zones** in [SPECIFICATION.md](SPECIFICATION.md)).
- **Clearing:** Pending-prune entries for a PID are discarded when (1) the app terminates, or (2) a *new* managed window (different `CGWindowID`) is discovered for that PID after the pending entry has aged past a short grace window. Very recent entries are retained because another same-PID window does not prove that a just-pruned `(pid, CGWindowID)` cannot still reappear.

## Floating Zone and Restore Protection

When a window is placed in the floating zone, it receives a 0.5-second protection period during which focus/front-most changes will not trigger occlusion-based floating-zone minimization. If a spurious focus event occurs during this period (e.g., macOS activating a sibling window after the displaced occupant is minimized), the floating-zone occupant is reactivated/raised so it remains visible and interactive. This prevents a newly placed window from being immediately dismissed. Exception: if the floating window is currently minimized (per the AX API), the protection-driven re-raise is skipped, so a user who quickly minimizes a just-placed floating window is not fought by a spurious unminimize.

The same protection mechanism applies when a WinShot restore focuses its floating window, so that internal restore operations do not fight normal layout behavior.

For ActiveFit candidate zones during restore, we temporarily suppress ActiveFit during the restore layout pass and then, after the restore settles, evaluate it once for whichever restored window has focus (not necessarily the one the restore focused, which allows for user refocus during the suppression).

## Occlusion-Based Floating Zone Minimization

When a managed window assigned to a tiling zone becomes front-most on a display, Zonogy checks whether that display’s floating-zone occupant is occluded by that occupied tiling zone. If it is occluded, minimize the floating window; otherwise leave it unminimized. Activating a placeholder follows the rules in **Promotion to tiling zone** in SPECIFICATION.md.

Implementation notes:

- Determine which windows are “in front” via `CGWindowListCopyWindowInfo` ordering (on-screen windows), using `CGWindowID` for stable identity.
- Trigger the occlusion check after the deferred-minimization debounce (~150ms) so window z-order has time to settle after activation/focus changes.
- Define occlusion as: at least one in-front occupied tiling zone's frame intersects the floating window’s bounds by more than a tiny threshold; ignore small overlaps (e.g., window shadows) to avoid false positives. Do not use the tiling window’s current bounds for this test, so ActiveFit reveal mode or other temporary drift outside the zone frame does not change the occlusion region.

## Directional Navigation Selection

Zone navigation selects structurally within a display; across displays, geometry picks the display and the entry into it is structural.

On one display, moves are read from the zone model — each tiling zone's column side and stack row, with the floating zone bar as the bottom-most stop below both columns. Crossing columns lands in the matching row: top to top, bottom to bottom, and a full-height column enters a stack at the stack's top zone. Off the floating zone bar, up climbs to the zone nearest the bar (a stacked bottom zone before a full-height column, then the lower zone index) and a horizontal press lands on the bottom-most zone of the column in that direction.

A press past the edge of the layout crosses to another display. Each display lies in exactly one direction from the current one: with overlapping x-ranges it is above or below, with overlapping y-ranges left or right. The press moves to the nearest display lying in the pressed direction (by center distance along that axis, then across it) and enters through its near side: from below, the floating zone bar; from above, the zone nearest the top edge (a stacked top zone before a full-height column); from the side, the near column at the matching row, with a bar entering at that column's bottom-most zone.

Each selection carries the trail of moves that produced it. A press exactly opposite to the trail's last move pops back to that move's source, so any path retraces step by step to the gesture's start. (Note that moves are not symmetric — a full-height column reached from a stack's bottom re-enters the stack at its top — which is why reversal is remembered rather than recomputed.) A jump starts a fresh trail.

A display key finds its display's last-used window in the same recency order as CmdTab and the Launcher. Because commits happen on modifier release, the gesture runs through a keyboard event tap rather than ordinary hotkeys. Jump keys ignore auto-repeat (a held cell key could otherwise keep adding zones), and a key the gesture takes stays taken until it is released, so a key still held when the gesture ends neither repeats into the focused app nor fires the shortcut behind it. The held modifier combination is configurable (at least two modifiers, like the mouse-gesture modifiers). The in-gesture action keys are borrowed from their shortcuts' bindings (Move Focused Window to Target Zone, Show Launcher, Add Zone, Remove Zone, Minimize Focused Window). The gesture snapshots the zones when it engages; commits re-check live occupancy. Anything that could invalidate the snapshot mid-gesture (another Zonogy shortcut firing, or a display change) cancels the gesture rather than letting a commit act on stale zones (except, of course, a zone the gesture itself adds, around which the gesture is rebuilt).

## Shortcut Conflicts

Overlapping shortcuts are shown, not prevented (as System Settings does). A shared chord only ever reaches one of its holders: an event tap that engages on it (Zone Navigation, CmdTab) swallows it before any hotkey fires, and duplicate hotkeys cannot both fire. Overlaps count Zone Navigation's chords (its modifiers plus its navigation keys) and a CmdTab shortcut's Shift variant, which cycles backward.

## Displacement Minimization Strategy

When a placement displaces an existing zone occupant, Zonogy picks one of two ways to minimize the displaced window:

- **Synchronous** (`DisplacementStrategy.synchronous`): minimize before the incoming window is positioned/raised. Setting `kAXMinimized = true` on a non-frontmost window can produce a brief visual flash of that window before its minimize animation; the exact mechanism isn't certain, but a "brief flash to key window" is a useful mental model. Running the minimize first means the flash happens while the incoming window is still hidden, so the user never sees it. Used by Zonogy-initiated single-window swaps where the source window already exists and no app launch is in flight (Launcher, drag-drop, moves between zones, etc.).
- **Deferred** (`DisplacementStrategy.deferred`): queue the minimize through `DeferredMinimizationCoordinator` (150ms debounce). Used by `placeNewWindow`, the entry point for any "a window arrived" placement (external unminimize/capture, plus internal callers: manual capture, recapture, startup, drag tear-out reassignment). When a launching app is processing its own queue of windows to unminimize, a synchronous minimize would land at the back of that queue and be re-unminimized — an infinite ping-pong. The debounce keeps resetting as arrivals come in, so displaced windows minimize only after the burst settles, by which point they're no longer in the app's queue. Trade-off: the flash artifact can appear over the new occupant, but external-arrival visuals are already imperfect (Zonogy doesn't control the unminimize timing); internal callers accept the same brief glitch to share one loop-safe entry point.

`DeferredMinimizationCoordinator` is also used by occlusion- and focus-driven floating-zone minimization. Queued minimizations are cancelled if the window is reassigned to any zone before the timer fires.

### Loop guard safety net

`MinimizeLoopGuard` catches the rare case where a synchronous-path minimize is rapidly re-unminimized by an app outside any launch burst. When two non-suppressed deminiaturize events arrive within 2 seconds for windows Zonogy programmatically minimized in the previous 0.5 seconds, the guard activates for 3 seconds; while active, `minimizeWindowProgrammatically` routes through the deferred queue regardless of the placement's requested strategy.

## Additional Notes

- `window_id`s should be monotonically increasing so logs stay unique; do not recycle identifiers after a window closes.
- When an application quits, immediately drop every managed window for that pid and resync so placeholders reappear in vacated zones. Zonogy notices quits by watching `NSWorkspace.runningApplications`. (Note: we don't use NSWorkspace's termination notification, which macOS skips for an application that is not a regular (Dock) application when it exits: some applications such as Find My turn background-only while quitting and no such notification is received.)
- All code logs through `Logger.debug(_:)`, which writes to the macOS unified log at info level (memory only) under the subsystem `com.dsemeas.zonogy`. The category is the name of the source file containing the call: for most types that is the type name, and each `AppController` extension file (for example `AppController+SleepWake`) is a category of its own. Every value is logged as public (unified logging would otherwise redact interpolated values).
- `Logger.error(_:)` and `Logger.keep(_:category:)` mark the lines macOS persists for days: unexpected failures at error level, and countable events at notice level under an explicit category of their own (such as `SlowAX`). The `log` tool labels notice level `Default` (`Df` in compact output); the Debug tab and SPECIFICATION.md use the tool's names, since those are what a reader of the log sees.
- Per-event chatter that repeats within one episode is coalesced into a first occurrence plus a count: events ignored during sleep/wake protection, and already-tracked windows within one capture pass.
- Debug toggles live in Preferences → Debug, default off, and apply immediately; time-travel capture remains shortcut-driven and independent of those toggles.
- **Notification suppression:** When Zonogy minimizes windows on its own initiative (e.g., bulk clear/reset, displacement, startup pruning, display removal), it suppresses the next `AXWindowMiniaturized` notification for those window IDs (one-shot) with a safety timeout (~3s) to avoid feedback. Because the notification is suppressed, Zonogy must take each of these windows out of its zone itself (a zone sync catches any it misses; see step 2 in [Zone Sync](#zone-sync)). Note: minimize shortcuts (Cmd-M, Control-Cmd-M, etc) don't suppress it, so their windows leave their zones through the normal notification handling. When restoring WinShot snapshots, Zonogy also suppresses the next `AXWindowDeminiaturized` notification for the restored external windows that are being unminimized and pre-positioned as part of the snapshot.

**Log monitoring tip:** To watch the live log output, run:
`log stream --level info --predicate 'subsystem == "com.dsemeas.zonogy"' | grep --line-buffered "keyword"`.
(`grep --line-buffered` streams matching lines without delay.)

## Work Off the Main Thread

Zonogy's state lives on the main thread, which also makes most of its Accessibility calls, so an application that is slow to answer can hold up Zonogy (see [Slow AX Call Logging](#slow-ax-call-logging) and [Applications That Stop Answering](#applications-that-stop-answering)). Work moves off the main thread in two cases: (a) when macOS waits on Zonogy's answer, so that Zonogy doesn't slow down other apps, and (b) for a few jobs that would otherwise keep the main thread waiting often or long.

**(a) Event taps.** macOS waits on each tap before delivering a keystroke or click, so the taps that watch input to other apps answer on their own threads. Keystrokes never wait for the main thread, and a click waits only if it may concern Zonogy, such as a press on the Dock or on a notification.

**(b) Background work.** Watching Notification Center, moving windows during a live zone resize or a drag by any part, and routine work such as writing the log, capturing windows, and checking for updates run in the background.

## Applications That Stop Answering

An AX request to a stuck application holds up Zonogy's main thread until the macOS timeout (about 1.5 seconds) fails it, and Zonogy's syncs and retries can send many such requests in a row. So once a request times out, Zonogy marks the application "unavailable". A background check then keeps asking the application (at most once a second) and clears the mark when the application answers or quits. While the application is marked:

- Most requests fail at once, without being sent.
- Some are sent without waiting for the answer, so that they take effect once the application handles them: minimizing or unminimizing a window, and turning [`AXEnhancedUserInterface`](#applications-with-enhanced-accessibility-on) back on.
- Some work waits for the answer: a requested capture (without counting against the capture retry limit), and the check that a programmatic minimize took effect (see [Retry Mechanisms Tied to Accessibility](#retry-mechanisms-tied-to-accessibility)).
- Placing one of its windows from the Launcher, DockMenus, or CmdTab shows a brief "not responding" message instead.

When the application answers, Zonogy catches up on what it may have missed meanwhile: it re-checks the full-screen state of the application's windows, captures its windows, and runs a full sync.

## Slow AX Call Logging

Every synchronous AX API call (e.g., `AXUIElementCopyAttributeValue`, `AXUIElementSetAttributeValue`, `AXUIElementPerformAction`, `AXObserverCreate`, `AXObserverAddNotification`), except the requests unconditionally sent to an [unavailable application](#applications-that-stop-answering), is wrapped in a timing helper. Calls exceeding 0.1s emit a single persisted `[SLOW-AX]` line (`Logger.keep` in the `SlowAX` log category) with the function name, attribute/action, duration (`took Nms`), AX status, target pid + bundle, and a `thread=main`/`thread=bg` tag; calls under the threshold are silent so normal operation adds no log noise. The `thread=` tag distinguishes main-thread blocks (which surface as freezes) from background-queue blocks (which show up as stalled UI updates).

To inspect slow calls (macOS keeps them for days):

- All slow calls: `log show --last 7d --predicate 'subsystem == "com.dsemeas.zonogy" AND category == "SlowAX"'`
- Only calls of 1 second or longer: pipe the above through `grep -E 'took [0-9]{4,}ms'` (the `{4,}` matches 4+ digit millisecond counts, i.e. ≥ 1000ms)

## Reducing Accessibility API Cost

Each synchronous AX API call is an inter-process request: the target application must be scheduled, read its own state, and reply. When Zonogy issues many such calls per second across many tracked windows, this drains battery both directly (Zonogy's own CPU work) and indirectly (waking applications that macOS's App Nap would otherwise leave idle). The mechanisms below keep that volume low without changing user-visible behavior.

### Liveness-check cache for prune

The destroyed-window prune pass runs on every full sync (see [Zone Sync](#zone-sync)). For each tracked window it first checks `CGWindowListCopyWindowInfo` (cheap, no per-app AX IPC). If WindowServer still lists a placed window and Zonogy has not recently confirmed that its AX element works, Zonogy checks the AX element currently associated with the window by requesting its role and position. If those queries fail, Zonogy applies the AX window-validation logic described under [AX destroy notifications for WindowServer-listed windows](#ax-destroy-notifications-for-windowserver-listed-windows) below.

The safety-net is throttled by a per-window timestamp cache with a 5-second time-to-live. The cache is also refreshed at notification dispatch time: any incoming AX move, resize, miniaturize, deminiaturize, focus-change, or main-window-change notification for a tracked window is itself proof the element is alive, so the corresponding cache entry is refreshed without an additional read.

### Skipping the safety-net for minimized windows

Even with the cache, the safety-net still fires for windows that haven't received recent AX notifications. When such a window is minimized, the read is wasted work: Zonogy isn't acting on its AX state, and the target application is more likely to be in App Nap, so the read forces a wake-up to confirm something the user can't observe. The safety-net is skipped entirely for minimized windows. `CGWindowListCopyWindowInfo` still runs unconditionally, so the primary destruction signal is unchanged.

### Single-pass window placement when the first pass settles

When applying a target frame, the placement code first chooses a position-vs-size order so the in-progress frame stays inside the visible display, applies it, and reads back the resulting frame to verify. If the first pass produced the target frame, the move is done. Otherwise, it follows up with the opposite order as a recovery step, falling through to the existing retry chain if needed.

### Reusing the current frame read

The move pipeline reads the window's current frame once at entry. The same value serves both the skip-if-at-target check and the placement step's apply-order decision.

## Accessibility API Workarounds

### Retry Mechanisms Tied to Accessibility

Zonogy uses five narrowly scoped retry/verification mechanisms to cope with AX timing and consistency issues: three are PID/application-scoped and two are per window. All of them are tied to concrete events (no global polling loops) and are explicitly cancelled when they are no longer needed or when the system goes to sleep.

- **(Per-application) destroyed-window validation retries (PID-scoped):** After AX-relevant lifecycle events (window focus changes, application activation/deactivation/hide), we schedule a short series of PID-scoped validation passes (≈0.2–3.2s backoff) when window liveness is inconclusive (see "Destroyed Window Detection" above). These retries are cancelled when the process exits, when all windows are pruned, or when displays go to sleep (`handleScreensDidSleep` calls `cancelAllValidationRetries()`).
- **(Per-application) AX window-capture retries (PID-scoped):** When a capture hits a transient failure (e.g., an AX request the application cannot answer yet, or a notification registration that failed), `WindowCapturePipeline` schedules a small number of delayed recapture attempts per PID, cancelled when a capture succeeds, the app exits, or the system goes to sleep.
- **(Per-window) AX frame application retries:** When Zonogy moves or resizes a window to its zone frame, it retries with backoff (≈0.25–3.0s, a few attempts) until the window's origin is at the target and the application has accepted the resize, i.e. `AXUIElementSetAttributeValue(…, kAXSizeAttribute, …)` returned `.success`. (Retries stop when zone geometry changes, when displays go to sleep, or when a move to another frame replaces them.) While retries are pending, ActiveFit postpones deciding whether to reveal the window. Applications answer a resize in three ways:
  - **Accepted, but short of the requested size:** the window has a size limit, such as a minimum width. Retrying stops, and ActiveFit handles any overflow. Exception: a window moved from another display. Right after the move, macOS can judge the new size against the old display, which can keep the window from reaching the requested size. So Zonogy retries such a window 0.25s later.
  - **Refused for a while:** retrying continues until the resize is accepted. NordVPN, for example, refuses to resize its window for about 2 seconds after the window appears.
  - **Always refused:** the window's size cannot be set (`AXUIElementIsAttributeSettable` reports `kAXSizeAttribute` as not settable), so ActiveFit decides at once instead of waiting for its retries. The retries themselves still run, in case a window that refuses only for a while (like NordVPN's) also reports its size as not settable; stopping them would leave such a window at its opening size.
- **(Per-application) focused-window check retries (PID-scoped):** The focused-window check classifies the frontmost application's focused window as `managed`, `confirmed unmanaged`, or `unresolved`. Its stored result hides zone resize bars on the focused display when focus is confirmed unmanaged or is on a managed window's sheet (see [Sheets, popovers, and other attached windows](#sheets-popovers-and-other-attached-windows)), so Zonogy does not draw interactive chrome over a focused window it does not control. Focus is confirmed unmanaged if it fails any of the application or window-level management rules (see `SPECIFICATION.md`). A failure that may be transient, such as a failed `_AXUIElementGetWindow` check or an application that does not answer, leaves focus unresolved instead; unresolved focus is treated as managed for suppression purposes and retried five times with PID-scoped exponential backoff (0.2–3.2s apart, about 6s in all; see **Focused-window check retries** in [SPECIFICATION-TIMERS.md](SPECIFICATION-TIMERS.md#ax-retry-mechanisms-exponential-backoff)). Retries are cancelled when focus resolves, the frontmost PID changes, or displays sleep. A focused window that passes every management rule but is not tracked also triggers a capture (see [Window Capture](#window-capture)). Focus on Zonogy's own windows is treated as managed (for how bars keep clear of its Preferences, tour, About, and software update windows, see **Resizing Zones** in [SPECIFICATION.md](SPECIFICATION.md)).
- **(Per-window) programmatic minimize verification (window-scoped):** For bulk programmatic minimize flows (especially WinShot restore and clear/reset-zones actions), Zonogy should not assume an AX minimize request "stuck" just because the AX call returned success. Some apps (eg Word) may change focus/activate sibling windows during a minimize burst, causing one requested minimize to be undone or ignored. After issuing each programmatic minimize, perform a short delayed AX-state verification (and one retry on failure) before finalizing cleanup/zone state for that window. The check:
  - Waits while the application is [unavailable](#applications-that-stop-answering), since it cannot report the state until it answers, and while the [loop guard](#loop-guard-safety-net) defers the minimize.
  - Stops if the window is restored meanwhile.
  - If even the retry fails: place the window as if it had just been unminimized.
  - Unhides a hidden application once none of its windows has a check pending (see **Application Hide** in [SPECIFICATION.md](SPECIFICATION.md)).

### AXWindowCreated for already-tracked windows (element rebinding)

Some applications can emit `AXWindowCreated` for a window Zonogy already tracks (same PID + `CGWindowID`) (eg Word). In these cases the notification may carry a fresh `AXUIElement` for the same underlying window. Zonogy must treat this as an element-rebind event (update the stored AX element, lookup mapping, and window notification registrations atomically), not as a new-window capture and not as a capture failure.

### AX destroy notifications for WindowServer-listed windows

Some applications emit `AXUIElementDestroyed` while the window stays open; others emit it when closing the window but leave the window registered with WindowServer. When WindowServer still lists the window, Zonogy:

- Keeps the window if its current AX element still identifies the same `CGWindowID`.
- Otherwise, requests the application's current AX window list. If another AX element identifies the same `CGWindowID`, Zonogy updates the tracked window to use it, treating this as an AX-element change rather than a window close.
- Prunes the window only if the AX window-list query succeeds, every current AX window can be matched to a `CGWindowID`, and none matches the tracked window's `CGWindowID`.
- Preserves the window and retries later if the AX window-list query fails or any current AX window cannot be matched to a `CGWindowID`.

The [full-sync destroyed-window prune pass](#liveness-check-cache-for-prune) uses these same checks, but because it was not triggered by `AXUIElementDestroyed`, it preserves a window that WindowServer still lists even when the AX window list does not contain it.

A prune decision still passes through the native-tab close-rebind described above, which may adopt a visible sibling with a different `CGWindowID`. Sleep/wake gating follows [SPECIFICATION-WAKE.md](SPECIFICATION-WAKE.md).

### User vs programmatic move/resize attribution

AX move/resize notifications (`kAXMovedNotification`, `kAXResizedNotification`) do not indicate whether the change was triggered by:

- the user (dragging the window or its resize handles),
- the application itself (internal panels, layout updates), or
- Zonogy (zone alignment, restores, pre-positioning).

Zonogy handles this with two complementary mechanisms:

- **After moving or resizing a window**, Zonogy briefly pauses drag and resize handling for that window to avoid mistaking its own changes for user actions. This also prevents feedback loops in which each move or resize triggers another.
- **Gesture heuristics for non-programmatic AX events:**
  - **Moves / drags:** To keep incidental and app-driven moves from counting as drags, an AXMoved burst counts as a user drag only while the left mouse button is down, and only once the window has moved a few points (without changing size to avoid potential confusion with resizing). Pointer movement, not just the window's reported moves, updates the drop target, since macOS can stop reporting a dragged window's moves once it crosses onto another display. Mouse-up ends the drag.
  - **[Dragging by any part](SPECIFICATION.md#dragging-windows-between-zones):** When the user holds Control-Command and drags from anywhere in a managed window, Zonogy intercepts the mouse press. Because macOS may still report the left button as up, Zonogy treats it as down until the user releases it. As the pointer moves, Zonogy moves the window by setting `kAXPositionAttribute`. It handles the resulting move notifications just as it would for a title-bar drag.
  - **Untracked windows from managed apps:** For an untracked window from a managed app, Zonogy tracks only add-zone and floating-zone edge targets. The edge indicator windows pass mouse events through during the gesture; on mouse-up, Zonogy sets the normal placement target that any later capture will use.
  - **Resizes:** In the normal resize path, most apps' non-programmatic AXResized is treated as a completed manual resize and the window is marked "detached" until another managed window on its display becomes active or that display's tiling geometry changes. For apps that opt into `snapToZoneOnSelfResize`, Zonogy attempts to recognize user edge-drag resizes (left-mouse down, or a very recent mouse-up grace window with the cursor near the window border). Full-screen transitions (native, or the configured non-native heuristic) also arrive as non-programmatic resizes but their sizes are macOS's, not the user's, so they are excluded.

This attribution work is used by:

- the drag-and-drop pipeline for moving windows between zones (showing overlays, choosing drop targets, finalizing on mouse-up),
- deferring placement during tab tear-out flows while the user is mid-drag,
- manual resize detachment and snapback, and
- app-specific self-resize snap-to-zone behavior (e.g., Zoom panels) without fighting deliberate user resizes.

### Sheets, popovers, and other attached windows

To the window server, a sheet (such as a save dialog) or a popover is a window of its own, attached to a parent window. The Accessibility API reports them less directly:

- While a sheet is open, it is reported as the application's focused window, in place of its parent window. Its role is `AXSheet`, and its parent chain leads to that window. The window's `AXChildren` usually lists the sheet too, but some applications (such as Firefox) leave it out.
- A popover can be missing from the application's window list, and no window-creation notification may arrive when it appears.

A sheet can be wider than its parent window. When one opens, macOS shifts the window if needed so that the sheet fits on screen, and puts the window back when the sheet closes.

Zonogy treats attached windows as part of their parent window, with one exception:

- Focus: focus on a sheet counts as focus on its window, which Zonogy finds by walking up the sheet's parent chain. This covers ActiveFit, frontmost-window tracking, the focused-window check, recency ordering, and WinShot active-window resolution.
- Zone resize bars are the exception: Zonogy isn't notified when a sheet resizes, so bars could end up over it. A focused sheet therefore hides all the bars on its display (see **Resizing Zones** in [SPECIFICATION.md](SPECIFICATION.md)).
- ActiveFit: a reveal fits the window and its sheets together (see **ActiveFit** in [SPECIFICATION.md](SPECIFICATION.md)). To measure the sheets, Zonogy looks among the window's `AXChildren`, and also measures the application's focused sheet when its parent chain leads to the window. Zonogy normally returns a window to its zone before revealing it, but skips that step while a sheet is attached, since it would briefly undo macOS's shift and show as a jump.
- Launcher: a window attached directly to a managed window doesn't count as covered (see **Covered unmanaged windows** in [SPECIFICATION-LAUNCHER.md](SPECIFICATION-LAUNCHER.md)). Because the Accessibility API can miss popovers, Zonogy asks the window server for each window's direct parent, using the private `SLSWindowQueryWindows` and `SLSWindowIteratorGetParentID` calls. If the parent cannot be determined, Zonogy treats the window as independent.

### Window subrole for minimized windows and windows of hidden applications

Some applications report the subrole for their minimized windows as AXDialogSubrole even if it later becomes kAXStandardWindowSubrole upon un-minimization, and some do the same for every window while they are hidden. So for enumeration of windows to manage, we don't check subrole for minimized windows or for windows of hidden applications.

### Applications with enhanced accessibility on

While an application's `AXEnhancedUserInterface` attribute is on, macOS animates the moves and resizes Zonogy makes to its windows, which can also leave a window at the wrong frame. Assistive applications such as VoiceOver turn the attribute on, and Firefox turns it on itself whenever an Accessibility client asks for its application role, so turning it off once would not last. Instead, each time Zonogy moves or resizes a window, it first checks the attribute; if it is on, Zonogy turns it off for those writes and then back on, so assistive applications keep working. Exception: Pre-positioning after a [notification click](#unminimize-after-a-notification-click) leaves the attribute alone, since checking it would wait for the application's answer.

### Pre-move feature

The pre-move feature pre-positions a minimized window: it sets the window's position and size while the window is still minimized, so the unminimize animation reveals the window already at its destination. The size is written both before and after the position (an application can ignore a height change written only after a minimized window moves to another display). Zonogy computes the frame from its own records, without asking the application.

#### Zonogy-initiated unminimize

When Zonogy unminimizes a window that needs to appear at a specific position (e.g., selecting a minimized window from Launcher in a zone, WinShot restore, etc.), it pre-positions the window and then unminimizes it async. (Async because unminimizing synchronously right after setting position/size results in the window sometimes visually appearing at its old location before snapping to the correct position. For the same reason, the pre-position writes wait for the application's answers.)

#### Unminimize after a notification click

To pre-position a window restored due to a notification click, Zonogy watches Notification Center through Accessibility, which reports each notification's frame and application. A click event tap, on only while a notification is showing, holds a press on a notification until the button comes up, to tell a click from a drag. For a click, Zonogy then pre-positions all of that application's minimized windows (we don't know which one will be brought up) and posts the press and release again. For a drag: after a drop, Zonogy pre-positions them the same way and then presses the notification through Accessibility (`kAXPressAction`).

To keep the click short, the writes don't wait for the application's answers, so this pre-positioning is best effort.

### Applications that restore a window's frame

Some applications restore a window's previous position, size, or both shortly after Zonogy places it. For example:

- **Phone** restores its window's opening position but keeps the size Zonogy requested.
- **Adobe Illustrator** can return an unminimized window to the position and size it had when minimized.

Zonogy watches for these changes during the first 2.5 seconds after capture (tiling zones only) or unminimize (all zones). It reapplies the requested frame at most once to avoid a loop and stops watching if the user moves or resizes the window. Zonogy corrects only changes that partially or completely undo its placement: a position or size that matches neither the original nor the requested one may reflect an intentional layout change by the application.

Zonogy's move and resize can take effect separately, and a window that appears to have returned to its original position or size may simply not have finished moving. To distinguish these cases, Zonogy checks that its previous observation showed the window at both the requested position and size. The one exception is a return to the entire pre-minimize frame, which Illustrator can restore before Zonogy ever sees the requested frame.

Note: We must avoid confusing a native tab merge with this; see [native tab merge](SPECIFICATION.md#native-macos-tabs).

### Focusing a specific window of another application

Making a window main or raising it while its application isn't frontmost puts the window behind the frontmost application's windows, even if it was originally in front of them. An unminimized window appears in front of every window, so raising it before its application is frontmost would hide it until the application activates. (As far as I am concerned this is a macOS bug.)

Because of this, with public calls alone, focusing a window of an application that isn't frontmost flickers whichever order is used: (1) Making the window main and raising it before activating the application hides a window that is in front, such as one just unminimized, until the activation lands (up to about 30 ms in testing). (2) Activating first instead brings forward the window the application last had frontmost, which covers the target until the raise lands; right after an unminimize, the application still treats that other window as its main window. (The accessibility attributes for choosing the main or focused window without raising it have no effect.)

So to focus a managed window whose application isn't frontmost, Zonogy has the window server activate the application with that window as its key window, in one step, as the Dock does: the private `_SLPSSetFrontProcessWithOptions`, plus two event records that make the window key. This doesn't reorder any window. Zonogy then performs `kAXRaiseAction`, which, with the application now frontmost, fronts the window if it is covered. (yabai focuses windows with the same sequence.)

When the application is already frontmost, Zonogy uses the public API: it sets the window's `kAXMainAttribute`, performs `kAXRaiseAction`, and only then calls `app.activate()`. The public sequence is also the fallback if the private calls are unavailable. Returning a display to its full-screen Space (see **Returning to the full-screen Space**) always uses it, since that Space switch is known to follow it.

### Unminimizing while an application hides the Dock

Some full-screen applications (eg games) hide the Dock through presentation options (`hideDock`) when they have keyboard focus. When the Dock is hidden in this way, other applications ignore an Accessibility unminimize: setting `kAXMinimizedAttribute` to false returns `.success`, but the window stays minimized. So when such an application is frontmost and Zonogy will unminimize a window and focus on it, Zonogy first activates itself through the window server (`_SLPSSetFrontProcessWithOptions`, as above). It then focuses the restored window as described above.

### Floating zone activation workaround

When placing a window into the floating zone, the window may fail to receive focus and appear behind tiled windows. Since the floating zone floats above tiled zones, this is the only placement where another window can obscure the placed window. The workaround (in `activateFloatingZoneWindow`) is to call `NSApp.activate()` to activate Zonogy first, then yield to the run loop via `DispatchQueue.main.async` before focusing the window as described above.

### Edge-pill drags at display boundaries

On displays placed above or left of the primary display (negative global coordinates), the system pins a hard-slammed cursor essentially on the display's boundary coordinate. Drag-session hit-testing resolves that position to the row just past the display, which no window's drag region can cover (regions are clipped to the visible display area) — so a fast external drag to such an edge never reaches the edge bar's drop handlers, no matter how the bar's window is framed.

Two measures compensate:

- **External-drag tracking:** Zonogy follows an external drag's cursor itself. It highlights the bar under the cursor, and holds a boundary-pinned drag a couple of points inside the edge so the system's own delivery finds the bar again — the drop then lands normally, and the drag image does not fly back to its origin as an unaccepted drop. If delivery misses anyway, Zonogy performs the drop on the bar directly on release (never for a drag cancelled with Escape).
- **Hit overhang:** each edge bar's hit rectangle invisibly extends a couple of points past its display edge. This serves Zonogy's own cursor tests: targeting when a managed window is dragged onto the bar (which has no nudge), and the external-drag tracking above — the tracking must first recognize a pinned cursor as being on the bar before it can highlight, nudge, or drop, and a rectangle ending flush at the edge would not contain a cursor pinned exactly on the boundary coordinate. The overhang applies only where the space past the edge is empty, never where another display adjoins (there the cursor travels through instead of pinning).

### Full-screen pause

Zonogy detects native macOS full-screen windows using the (undocumented)`AXFullScreen` AX attribute for native-full screen mode (ie green-button kind), and with additional detection for non-native-full screen. The big picture intent is to "pause" Zonogy (no UI, no targeting) on a display in full-screen mode, and target another display instead.

Some full-screen exits emit no resize event, which would leave a display stuck in pause after its full-screen window is gone. Focusing an ordinary window on a paused display prompts a check of the recorded full-screen window. Keep the pause while a native full-screen window's Space still exists, or while a non-native full-screen window still matches the full-screen rule and remains on the active Space. (Another window covering it is not a full-screen exit.)

Both full-screen kinds use the same arrival rules (see **Full-screen pause** in [SPECIFICATION.md](SPECIFICATION.md)). Deferred windows stay tracked but unassigned. For these windows, we retry normal placement on full-screen exits and during the existing Space-change rescan, once the destination display is unpaused and showing a regular Space. (macOS can report an exit before the Space switch finishes.) Note that there is no "deferred list". Instead these retries find deferred windows by scanning all tracked, unminimized windows without a zone. Full-screen windows, records with no live window, and windows awaiting minimization are excluded because they are not waiting for placement.

#### Native full-screen

We listen to `kAXResizedNotification` which fires when windows enter/exit full-screen mode, and query the `AXFullScreen` attribute via `AXUIElementCopyAttributeValue`. We use 250ms debounce. (Of course, we also handle window closure and app termination.)

At startup (after window capture) and after display reconfiguration, we also iterate all managed windows and check their `AXFullScreen` attribute. We also re-scan full-screen state after active Space changes, since some apps (e.g., Safari video) don't emit resize events for their full-screen windows. This rescan is debounced and uses the same `AXFullScreen` query pipeline.

**Returning to the full-screen Space:** When a display has a native full-screen window, MacOS creates a new Space for it on that display. Although Zonogy's pipelines try to target another display, we can't completely stop windows opening in the display that's in full-screen mode. If a window opens on that display, MacOS switches Spaces. This is undesired--instead we want to place any managed window opened in that way into a zone in another (non-full-screen) display and go back to the full-screen Space so we are not interrupted. (For example, we are watching a movie in full-screen, and doing other things at the same time on another display.) To get this behavior, we monitor Spaces through another private API (see "CGS Spaces queries" below).

#### Non-native (heuristic) full screen

For managed apps with exception `treatAXUnknownFullWidthAsFullScreen`: for windows whose AX subrole is `AXUnknown` (such as Keynote's slideshow window), we treat them as full-screen if their AX frame width matches the display width exactly. Native full screen shows windows like these too (the toolbar at the top, or a window shown while entering or leaving full screen), so this rule ignores them while their app has a native full-screen window on the display.

### CGS Spaces queries (native full-screen only)

Going back to the full-screen Space (per the previous section) depends on knowing whether that Space still exists while another Space is showing on the same display. `AXFullScreen` tells us a window claims to be full-screen, but it doesn't say whether its full-screen Space is the active one. The standard on-screen window list (`CGWindowListCopyWindowInfo`) doesn't help either — it only includes windows in the currently active Space, so a window on an inactive full-screen Space looks the same as one that has exited full-screen.

CGS Spaces (`CGSCopySpacesForWindows` + `CGSSpaceGetType == kCGSSpaceFullscreen`) answers the question directly: it reports which Spaces a window currently belongs to. We rely on it in places where we would otherwise mistakenly drop Zonogy's full-screen pause.

**Leaving full-screen for WinShot:** Writing `false` to `AXFullScreen` makes the app leave full-screen as the green button would. The chosen arrangement opens only once the display has fully left full screen, which takes two signals besides the pause clearing. First, `CGSCopyManagedDisplaySpaces` reports that the display's current Space is no longer a full-screen Space. Second, the former full-screen window is back on screen. If the signals do not both arrive within a few seconds, the arrangement is not opened (see [SPECIFICATION-TIMERS.md](SPECIFICATION-TIMERS.md)).

---

## Timers

For a complete inventory of all timers and delay mechanisms (AX retries, debounce, protection periods, etc.), see [SPECIFICATION-TIMERS.md](SPECIFICATION-TIMERS.md).
