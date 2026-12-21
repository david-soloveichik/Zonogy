# Zonogy Regression Notes

Use this file as a pre-change checklist for tricky behaviors that have regressed before or seem likely to.
Each entry is a brief bug report plus something an LLM should be sure to think about to avoid regressing when editing related code.
Keep entries short. When applicable, prefer phrasing them generally rather than tying them too tightly to one specific change, since the LLM should be able to figure out the rest when guided this way.

- Bug report: Sometimes if window A is in a tiling zone and window B is in floating zone, then minimizing A also minimizes B.
  - Think about: Focus/activation and sync can race.

- Bug report: Normal Zonogy behavior can steal active status from windows.
  - Think about: Ordinary UI repositioning, retargeting, and recovery paths should not activate Zonogy or change focus unless that behavior is explicitly intended.

- Bug report: Returning to a full-screen video after relocating an externally opened window can generate focus/main-window notifications for the video's regular browser window, causing Zonogy to relocate that window too.
  - Think about: Returning to full screen must not relocate sibling windows in response to its own focus notifications.

- Bug report: Opening an ordinary window over a non-native full-screen window (such as a Keynote slideshow) clears the display's full-screen pause even though that window still covers the display.
  - Think about: Focus alone does not prove full-screen exit. A non-native full-screen window uses a regular Space, which does not make its display available for placement; when all displays are full-screen, arrivals must wait until either display is available.

- Bug report: While an app holds a display in native full screen, it can show other full-width windows there (AppKit's toolbar; the window Chrome shows while leaving full screen). Mistaken for a separate non-native full-screen window, such a window replaced the real full-screen window in the display's tracking, so the real window's exit resize was treated as a manual resize.
  - Think about: The native window stays the display's full-screen window until it exits; the same app's other windows there belong to it and must not displace it.

- Bug report: Repeated full-screen recovery passes can re-place a displaced window before its queued minimization runs, evicting the window just recovered.
  - Think about: An unassigned window awaiting minimization is not a deferred arrival.

- Bug report: If a managed tiled window is manually resized larger, zone resize bars can remain drawn over the active window.
  - Think about: Refresh resize-handle descriptors on non-programmatic resize notifications, and keep overlap clipping/hiding rules in one pure policy helper that covers all tiling zones.

- Bug report: Zone resize bars showed over a Firefox dialog (a sheet). ActiveFit also moved Firefox's window back after it had been shifted to fit its sheet on screen, leaving the sheet partly off screen.
  - Think about: A focused sheet counts as its window for focus-driven behavior, but it is still a window Zonogy does not manage, and it can extend past its window. Some apps (Firefox) don't list a sheet among the window's AX children. macOS shifts a window to fit its sheet, so moving the window back to its zone while the sheet is open shows as a jump, however brief.

- Bug report: After zone resizing, the Codex window can "jump" toward an older zone position a moment later.
  - Think about: Delayed AX frame retries can outlive newer retargeted moves; cancel/invalidate stale retry chains on retarget and guard retry work items so replaced chains cannot execute.

- Bug report: A newly created window (eg Chrome) routed into zone 2/3 can enter ActiveFit reveal mode before it resizes to the zone size, leaving it not filling the zone.
  - Think about: Entering reveal mode calls moveWindow which cancels the pending frame retry chain. ActiveFit must skip reveal evaluation when a frame retry is pending and re-evaluate when the retry settles, except for a window whose size is not settable (eg Safari's Settings): its retries can never resize it, so waiting only delays its reveal by the whole chain (~5 s).

- Bug report: A newly created window opened into a tiling zone can keep its opening size instead of filling the zone (eg NordVPN), then only snap to the zone later when an unrelated event triggers a fresh sync.
  - Think about: An app can reject the initial AX size write (window queried microseconds after creation) while the position write succeeds. Need an appropriate retry mechanism.

- Bug report: Native macOS tabs can be captured as separate windows because `_AXUIElementGetWindow` reports a fresh `CGWindowID` before `CGWindowListCopyWindowInfo` exposes its bounds.
  - Think about: When native tab handling is enabled, eligible unplaced windows should wait for a live WindowServer frame before normal placement so same-frame tab replacement can run. "Unplaced" includes already-tracked windows that are not assigned to any Zonogy zone; do not limit this to never-seen `CGWindowID` values.

- Bug report: Rapid Terminal tab changes can make the placed tab backing lose both its live WindowServer frame and current AX frame during adoption, causing the newly active tab to be captured as a new window and placed in another zone.
  - Think about: The native-tab adoption path should fall back to the placed window's remembered frame after confirming its old `CGWindowID` no longer has a live WindowServer frame.

- Bug report: After the user drags a tiled window's last native tab into another window, Zonogy can pull the merged window back to the source zone.
  - Think about: Check both `AXMoved` and `AXResized` for a [native tab merge](SPECIFICATION.md#native-macos-tabs). Focus follows the drag, but the application reports the merge after mouse-up. Repositioning either window on a focus change or at mouse-up can prevent a match. Keep the destination's `windowId` and zone and track whichever tab is visible.

- Bug report: Move a Finder tab to a new window and quickly drag it back. The merged window can jump to the zone Zonogy assigned to the new window.
  - Think about: Finder can open the new window directly over the original, so merging the tab back looks like a return to the opening frame. Check for a merge before correcting the frame, even during the first 0.5s after placement. Also test two separate windows that overlap exactly.

- Bug report: Selecting or dragging a parked native-tab window from Launcher, DockMenus, CmdTab, or another explicit chooser can place one tab identity in a tiling zone while sibling tab identities later get placed separately, making one real window appear to occupy multiple zones.
  - Think about: Explicit placement paths should not assign minimized windows directly. Set the intended target, then let the deminiaturize notification run unsuppressed so native-tab replacement can collapse the active tab into an existing placed managed window before any normal placement, and focus the resulting visible window afterward.

- Bug report: A full sync can see a placed native-tab backing missing from the global WindowServer snapshot and prune it before the safer PID-scoped close-rebind has a chance to adopt a surviving sibling tab.
  - Think about: Full sync should defer placed native-tab stale candidates to PID validation instead of choosing a sibling or pruning directly from a global WindowServer snapshot miss.

- Bug report: A newly discovered managed window can clear a very recent pending-prune entry for another window from the same PID before that original window has had a chance to reappear.
  - Think about: Same-PID new-window cleanup should preserve very recent pending-prune entries generally; this is not specific to native tabs and should not depend on the native-tab handling preference.

- Bug report: After sleep/wake or display-change recapture, a pruned window can be re-placed from stale recapture state, leaving a tiling zone falsely occupied and routing subsequent windows into the floating zone.
  - Think about: Recapture placement must revalidate candidate IDs against the live registry, and sync must clear any zone occupant IDs with no managed window.

- Bug report: After wake, recapture can place a stale tracked-but-unzoned native-tab identity into a new zone even though it was not seen live during that recapture, making the visible tab jump while the old zone remains falsely occupied.
  - Think about: Recapture should only place unzoned candidates that the same recapture pass revalidated as live with a WindowServer frame.

- Bug report: Restoring a WinShot snapshot with an empty tiling zone can leave that zone without its placeholder because restore sync ran before removing windows that should be absent.
  - Think about: WinShot restore must remove non-snapshot windows from their zones before its sync pass (minimizing them can come later) so placeholder reconciliation sees the final occupancy state.

- Bug report: Launcher auto-show can close almost immediately because focus-based dismissal races the panel open.
  - Think about: Preserve a real post-open grace window so focus-based dismissals (e.g. macOS auto-focusing another window after a close/minimize) cannot race the panel open.

- Bug report: Holding Control-Command after an external drag stops moving can show the intercepted zone overlay, but releasing without another mouse move drops nothing.
  - Think about: `flagsChanged` alone must not arm the intercepted overlay. Only a subsequent drag move should promote to Control-Command interception; otherwise keep the stationary UI truthful (including leaving empty-zone placeholder behavior unchanged).

- Bug report: A drag aimed at the add-zone pill or floating-zone pill can be stolen by an underlying tiling zone.
  - Think about: Edge-pill targets must take precedence over overlapping zone targets across drag contexts, and drag/highlight UI should stay truthful about which destination will actually win.

- Bug report: Sleep/wake can leave delayed retries or timers running into AX-not-ready periods, causing false window pruning or other incorrect lifecycle actions.
  - Think about: Route sleep-sensitive timer/work-item cancellation through `cancelSleepSensitiveAsyncWork(reason:)` (in `AppController+SleepWake.swift`), only resume AX-dependent work after wake readiness gates are satisfied, and keep sync-pruned windows in deferred-prune bookkeeping long enough to restore the same `windowId` if the same pid/CGWindowID reappears.

- Bug report: Launcher app-list cache can load or refresh in the background while the Launcher is open, but the visible list stays stale until close/reopen.
  - Think about: Keep load behavior consistent across startup, manual, and automatic paths, and refresh live Launcher app-list state in place (without dismissing) whenever a cache load completes.

- Bug report: Launcher can appear somewhere other than the targeted zone.
  - Think about: Preserve the invariant that Launcher only ever follows the real current target and never keeps an independent destination.

- Bug report: Launcher and CmdTab chooser can both remain visible.
  - Think about: Explicit Launcher opens should hand off from CmdTab, while automatic Launcher opens should be suppressed until CmdTab is gone.

- Bug report: After an application quits while the Launcher is open (for example, after a forwarded Cmd-Q), the Launcher stays open but no longer takes typing.
  - Think about: Some applications quit without NSWorkspace's termination notification (Find My turns background-only first), and AppKit can report the Launcher's lost key status only after the quit is seen. Quit detection must cover both, and `isTerminated` lags an application's removal from `runningApplications` (ChatGPT, which exits seconds after closing its window, left the Launcher deaf every time).

- Bug report: Placing a window into zone 2/3 can visibly flicker (rest-position move(s) before reveal).
  - Think about: Avoid immediate duplicate geometry writes for a just-placed window before ActiveFit reveal applies.

- Bug report: When a launching app processes its own queue of windows to unminimize, synchronously minimizing the displaced occupant appends it to the back of that queue, where the app re-unminimizes it — infinite minimize/unminimize loop.
  - Think about: A programmatic minimize issued during an app's own unminimize burst can be picked up and undone by the app's pending queue. Sequence or defer such minimizes so they don't feed the burst, and have a fallback that detects the loop and breaks it.

- Bug report: A managed window can lose its zone and appear behind a placeholder while the real window remains open. This can follow a spurious `AXUIElementDestroyed` (for example, Finder recycling an element during rename) or a failed AX liveness read while the login screen is active (for example, pressing the laptop power button). Background windows are especially vulnerable because only the returning frontmost app receives an immediate activation capture.
  - Think about: The lifetime of an AX element is not always the lifetime of its window, and AX can be unreliable during sleep/wake.

- Bug report: Some applications leave a closed window registered with WindowServer, so DockMenus continues listing an orphan.
  - Think about: WindowServer and AX can disagree about liveness: WindowServer may retain a closed window, while an AX failure may be transient.

- Bug report: Sticky Resize and ActiveFit both move and track a right-column window's frame on focus/activation events and can desync — Sticky Resize's size restore, its focus-loss snapback to the zone frame, and ActiveFit's reveal/rest transitions each run without fully accounting for the others. Symptoms seen: the window hanging off-screen at rest while ActiveFit still thinks it is revealed; thrashing between rest and reveal under a burst of notifications (e.g. Messages on unminimize); and stale reveal state after snapback, leaving resize-bar avoidance and frame-retry suppression keyed to a reveal frame the window has already left.
  - Think about: While a right-column window is revealed, ActiveFit is the single owner of its frame (it already folds the remembered sticky size into its reveal candidate). Every other frame path — Sticky Resize restore, manual-resize snapback, zone sync — must leave a revealed window alone rather than move it; ActiveFit decides when to return it to rest (on focus to another managed window, minimize, close, etc.; it deliberately keeps reveal when focus goes to an unmanaged/untracked window). ActiveFit must also reassert the reveal when the window's actual frame no longer matches its cached reveal frame rather than trusting stale state.

- Bug report: Removing a lower-index zone can reindex an ActiveFit reveal-mode window from zone 2 to zone 1, but the reveal-state cache still names the old zone 2 when exiting reveal mode. The stale rest transition can move the window back into the new zone 2, stacking it with that zone's occupant.
  - Think about: Rest-mode transitions should use the window's current zone assignment after reindexing, falling back to cached reveal state only if the current assignment is unavailable.

- Bug report: Activating another app can focus a managed window without delivering an AXFocusedWindowChanged event for the arriving app.
  - Think about: Mirror the Sticky Resize restore path from NSWorkspace activation when a tracked focused managed window is already known.

- Bug report: DockMenus window rows can stop highlighting on hover even though the app header still highlights.
  - Think about: Tracking areas in shared interaction views should use `.activeAlways` rather than `.activeInKeyWindow`, since the view may be hosted in non-activating panels that never become key.

- Bug report: Dock-icon drags can hide the local pointer during screen capture, miss the drop, or jump the pointer back to the Dock on release. (In contrast, DockMenu window-row drags remain fine.)
  - Think about: Where mouse events are intercepted, which parts of the gesture macOS receives, and the side effects of synthetic events.

- Bug report: In some rare circumstances, hovering Dock icons can silently stop showing DockMenus until the feature is toggled off and on.
  - Think about: The Dock can rebuild its accessibility hierarchy in place, potentially leaving the hover observer attached to a stale AXList element.

- Bug report: Dragging a managed window across a display boundary can make macOS resize the window itself (e.g. clamping an oversized window to fit the display it is crossing into), firing a stream of non-programmatic AXResized events. Handling these as user "manual resize ended" corrupts manual-resize/Sticky-Resize state and thrashes the resize bars for the whole drag.
  - Think about: During a manual drag the OS can resize the window on its own, not just move it; resize handling should recognize an in-flight drag rather than treat those as a user resize.

- Bug report: A window that disappears mid floating-zone-drag (e.g. a Chrome tab tears out into a new window, or the window is minimized while being dragged) can leave the blue zone overlays stuck on screen until the app restarts, and a stale drag session can hijack the next drag.
  - Think about: Floating-zone drags and tiled drags keep separate state and overlays, so any path that ends a drag — including the window vanishing mid-drag — must tear down whichever kind is active.

- Bug report: Fast external drags slammed to the bottom edge of a display sitting above/left of the primary display (negative global coordinates) missed the floating zone bar entirely — no expansion, no drop — while the same gesture worked on the primary display.
  - Think about: AppKit drag delivery structurally misses a cursor pinned on a display boundary (drag regions are clipped to the on-screen area), so the edge pills need app-side hover/drop handling keyed off precise cursor positions. Prefer nudging a pinned drag back inside the bar so the system delivers the drop itself (a synthesized drop leaves the drag image flying back to its origin); a synthesized drop must stay a last resort that fires only where AppKit provably cannot deliver, and never for a cancelled drag session. Hit areas may overhang a display edge only into void, never into an adjoining display.

- Bug report: Clearing zones left a placeholder with a large stale pass-through hole over nothing: the post-sync hole refresh ran while the just-minimized windows' animations were still in flight (the WindowServer lists a minimizing window as on-screen until its animation completes), and the suppressed miniaturize notifications skipped the sync that would have recomputed.
  - Think about: Pass-through holes must also be refreshed when a miniaturize notification arrives, before any event-suppression early return, since suppressed (programmatic) minimizes bypass the usual sync trigger.

- Bug report: A floating-zone occupant can end up booked against one display while physically sitting on another (e.g. Zoom re-materializing its window on a different display during a deferred-prune restore), leaving it invisible to WinShot, resize-bar avoidance, and zone promotion on the display it actually occupies.
  - Think about: Floating-zone occupancy is bookkeeping keyed by display, and several paths update the booking without physically placing the window. Any such path (deferred-prune restore, app-driven moves) must reconcile the booked display against the window's live frame.

- Bug report: When Zonogy unminimizes or places a window of an application that isn't frontmost, the window can appear, briefly vanish behind the frontmost application's windows, and reappear (seen in WinShot restore and Launcher placement). WinShot restore can also leave its active window behind other restored windows.
  - Think about: An unminimized window appears in front of every window, so after several windows are restored, the last one restored is in front: re-focus the intended front window after each restore. Raising a window or making it main while its application isn't frontmost puts it behind the frontmost application's windows, even if it was in front of them. So don't raise a background application's window that is in front of the frontmost application's windows (raising one that sits behind them is fine), and focus other applications' windows as described in "Focusing a specific window of another application" in SPECIFICATION-IMPLEMENTATION.md.
