# Zonogy Window Manager for MacOS

## Overview

Zonogy is a variation on a tiling window manager built around the concept of **zones**. Traditional tiling managers are “twitchy”: the layout constantly reflows as you open/close windows, causing distracting resizing and repositioning. Zonogy addresses this by keeping a set of tiling zones per display that can remain present even when empty, so the layout is stable and the user can reserve space for future windows. At any time, one destination is **targeted**, and new/unminimized windows flow into that target predictably. Zonogy also includes a (per-display) **floating zone** to float a single window above the tiled layout.

## Core Concepts

### Zones

Zonogy organizes managed windows into **zones**. Each display has 1–4 **tiling zones** (indexed 1…zoneCount; the maximum depends on the selected zone layout, see **Tiling Layout and Spacing**) that form the main layout, and one **floating zone** used for floating a single window above the tiled layout.

A zone contains at most one unminimized managed window or is empty. Minimized windows do not belong to any zone. (Throughout this specification, "managed window" refers to windows from other applications that Zonogy positions.)

Empty tiling zones are represented by placeholder windows (except in UnderCovers mode). Empty floating zones have no placeholder.

At any moment exactly one zone is targeted. Newly created or unminimized windows are placed into the targeted zone (moving across displays if needed).

If the targeted zone already holds a managed window, the new window replaces the occupant and the displaced window is minimized. (If the tiling zone is empty and represented only by a placeholder, that placeholder is closed.)

Detailed targeting controls, tiling layout rules, placeholder behavior, and floating-zone behavior are specified in **User Interactions** below.

### **CRITICAL: Coordinate System**

**All zone frames, window positions, and dimensions MUST use screen coordinates with y:0 at the top-left corner of the display.**

This is fundamentally different from Cocoa/AppKit coordinates which have y:0 at the bottom-left:

- **Screen coordinates** (used by Accessibility API and zones): y:0 is at the **TOP-LEFT**, y increases **DOWNWARD**
- **Cocoa coordinates** (used by NSScreen, NSWindow): y:0 is at the **BOTTOM-LEFT**, y increases **UPWARD**

**Implementation requirements:**

1. All zone frames computed by `ZoneLayout` and stored in `ZoneController` must be in screen coordinates
2. When obtaining display bounds from `NSScreen.visibleFrame` or `NSScreen.frame`, **convert from Cocoa to screen coordinates**
3. When positioning **AppKit windows** (placeholder windows), **convert from screen to Cocoa coordinates** before calling `setFrame()`
4. When positioning **external windows via Accessibility API**, use screen coordinates directly (no conversion needed)
5. All logging must report frames in screen coordinates

**Example for 3-zone layout on a 1080p display:**

- Zone 1 (left column): `{x: 0, y: 0, width: 960, height: 1080}` — starts at top-left
- Zone 2 (right-top): `{x: 960, y: 0, width: 960, height: 540}` — **y:0 is at the TOP**
- Zone 3 (right-bottom): `{x: 960, y: 540, width: 960, height: 540}` — y:540 is **BELOW** zone 2

Never mix coordinate systems or windows will be positioned incorrectly.

### **IMPORTANT: Screen Identity and Logging**

Zonogy has two different ways of referring to a “display”, and mixing them causes very confusing logs and bugs:

- **`CGDirectDisplayID` (aka `displayId`)**: stable identifier used for all internal per-display state (zone controllers, snapshots, floating zones, etc).
- **Screen index (0, 1, 2, …)**: user-facing identifier used in logs (matches `winmanmon` / `NSScreen.screens` ordering). This ordering can change when displays are added/removed/rearranged.

**Implementation/logging requirements:**

1. Never treat a `CGDirectDisplayID` as a screen index in logs (avoid messages like “display \(displayId)”).
2. When logging a display, prefer a single helper that formats something like `screen <index> (displayId <id>)` when helpful, so it’s obvious which identifier is being used.

### Window Management Criteria

We manage a window if it passes **all** of the following conditions (see `winmanmon` source code for how it collects this information):

- **Role: AXWindow** and, if the window is unminimized and its application is not hidden, **Subrole: AXStandardWindow** (ONLY AXStandardWindow; NOT AXDialogSubrole or any other subrole). (We do not perform the subrole check for minimized windows, or for windows of hidden applications, because some applications report them as AXDialogSubrole; see "Accessibility API Workarounds" below.) Apps whose windows report non-standard roles or subroles can opt in to management via `manageNonStandardWindows` (see Configuration below).
- **Title: any** (empty titles are allowed by default; apps can opt out via `disallowEmptyTitleWindows`)
- **isMovable: T** (window position can be modified)
- **hasZoom: T** (window has a zoom button)
- **Height: >= 250px** (window must be at least 250 pixels tall)
- **_AXUIElementGetWindow** returns a valid `CGWindowID` for the window

A managed window that later fails one of these conditions stays managed, unless an exception change causes the failure (see **Preferences → Exceptions**).

### Window Identifiers

Every managed window (from other applications) receives a sequential `windowId` used as the source of truth for zone assignments, even when the window also has a `CGWindowID` (obtained via `_AXUIElementGetWindow`). Placeholder windows do not have windowIds—they are owned directly by zones. Always log both identifiers when the CGWindowID value exists.

### Native macOS Tabs

Native macOS tabs appear as separate windows with different `CGWindowID` values and AX elements even though the active tab occupies the same visible top-level window frame. Zonogy represents such a window with a single managed window corresponding to whichever tab is currently active. (If Native Tab Management is disabled, we do not do anything special to handle tabs, effectively assuming they aren't used.)

The big picture is that: (1) When user switches to another tab in a window (could be switch, new tab, or delete tab which refocuses), reuse the old window's slot for the new active tab (heuristics described below). This is hooked to notifications that could detect a new window or window focus change. (2) When user closes a tab, this might result in a notification of window closure prior to window focus change. Normal handling would empty the zone (opening Launcher, etc), which we don't want. So when we detect that a window seems to be missing: we need to rebind instead if heuristics detect tab closure. (3) When user drags the last tab of one managed window into another managed window, collapse the source managed window into the destination managed window.

1. When we detect an eligible, unminimized window that is not placed in any zone:
  a. Wait until the WindowServer exposes a live frame for its `CGWindowID`.
  b. Among placed managed windows from the same process, consider only those that are not minimized and whose own `CGWindowID` no longer has a live WindowServer frame, and compare the new frame against each such window's current Accessibility frame, falling back to its remembered frame if AX cannot provide a frame. (On a real tab switch the previous tab's WindowServer frame is withdrawn before the new tab's appears, so a placed window that still has a live frame is a genuinely separate window—not the tab being switched away—and is skipped. This avoids a false match between two distinct windows that merely share a frame.)
  c. If the x-position, y-position, and width coincide within normal rounding tolerance, reuse the existing placed managed window's `windowId` and zone assignment while replacing its backing AX element and `CGWindowID` with the candidate window. Height is deliberately not compared (Terminal found to change height). This replacement does not place the candidate through the normal new-window path, so no retargeting, etc.

2. When a managed window in a zone appears to close: Before normal deferred pruning, we look for a sibling window of the same process that is currently visible by WindowServer, is not already placed in a Zonogy zone of its own, and whose position and width coincide with the managed window's remembered frame (height is not compared, as in the switch case). ("Remembered frame" because the closed `CGWindowID` might not have a frame any more in CG or AX.) If such a window is found, we rebind the managed window to it, keeping its `windowId` and zone, instead of treating the window as closed. If none is found, the window follows the normal deferred-prune/removal path.

3. If an application moves or resizes one placed window to match the position and width of another from the same process, Zonogy normally assumes a tab merge. The merged window retains the destination's `windowId` and zone, and the source zone is emptied.

   An [application restoring a window's frame](SPECIFICATION-IMPLEMENTATION.md#applications-that-restore-a-windows-frame) can produce the same match. In this case, Zonogy assumes a tab merge only if at least one window no longer has a live WindowServer frame.

> **Caveats and Known bugs.** (1) Our native tabs handling assumes that the CG state has settled by the time that Zonogy receives the notifications. If not, this could cause some race conditions (although item 1 waits for a live frame so it might be shielded?). (2) "Merge All Windows" doesn't emit any window notifications, so we miss it. (3) The frame check is inherently inelegant.

## User Interactions

> Note: For simplicity, this specification refers to keyboard shortcuts, gesture modifiers (mouse gestures and zone navigation), and zone-navigation keys by their defaults (for example, Control-Command). They are user-settable in Zonogy Preferences → Shortcuts. Overlapping shortcuts are marked with a warning (see **Shortcut Conflicts** in [SPECIFICATION-IMPLEMENTATION.md](SPECIFICATION-IMPLEMENTATION.md)). Likewise, it calls Zonogy's highlight color blue, its default (see **Highlight Color and Opacity**).

### Tiling Layout and Spacing

Zonogy tiles each display as two side-by-side columns; a column holding two zones stacks them top and bottom. Zonogy Preferences → Zones offers three zone layouts, presented as clickable pictures of the arrangement:

- **Add bar on right**: the add-zone bar sits on the right display edge. Zone 1 fills the left side; zones 2 and 3 stack on the right (zone 2 on top). Maximum 3 zones.
- **Add bar on left**: the mirror image. The add-zone bar sits on the left display edge. Zone 1 fills the right side; zones 2 and 3 stack on the left (zone 2 on top). Maximum 3 zones.
- **Add bars on both sides** (default): add-zone bars sit on both display edges, and each side holds up to two zones, for a maximum of 4 zones. Zone numbers follow creation order rather than fixed positions, so the same zone count can tile either side (for example, 3 zones can be one zone on the left with two stacked on the right, or the reverse).

In every layout, one zone spans the full display and two zones split it left and right. Within a stacked side, the lower zone number is on top.

The layout choice applies to all displays and persists across restarts. Switching layouts re-tiles each display in place: zones keep their numbers and windows. A zone beyond the new layout's maximum is removed and its window minimized.

Both windows and placeholders preserve an 8 pixel buffer at the outer display edges. When two zones share a boundary, they split that buffer evenly so the visible gap between their contents is exactly 8 pixels (each zone contributes 4 pixels along the shared edge) for a consistent grid.

### Placeholders

Placeholder windows are translucent, frameless stand-ins for empty tiling zones. They have a rounded rectangle border and no title bar or standard window controls. A large semi-translucent blue button in the upper-left corner shows "×" (to remove the zone) or "⌄" (to enter UnderCovers mode; see **Special Features**). A search pill at the top center opens the Launcher (see [SPECIFICATION-LAUNCHER.md](SPECIFICATION-LAUNCHER.md)). Both controls brighten slightly under the cursor, and the search pill stays brightened while the Launcher is open on its zone. When a placeholder's zone is targeted, its border is highlighted with a bluish tint to make the target destination visually clear.

Placeholders stay anchored to their zone: dragging their surface does not reposition them, and they cannot be resized by dragging their edges. Resize zones via zone resize bars (see **Resizing Zones**).

**Click-through over covered windows.** An unmanaged window can get stuck behind a placeholder. To keep such a window user-reachable, the placeholder allows clicks and drags to pass through to the window beneath where it overlaps that window. (Unmanaged windows are the motivation, but handling all windows uniformly is simpler and harmless.) Placeholder border, blue button, and search pill don't pass through. Mechanism: macOS routes mouse events through fully transparent window pixels, so the placeholder interior is painted at an imperceptible opacity everywhere except those overlaps. The pass-through region is recomputed as windows change (focus changes, layout syncs, new windows, clicks on the placeholder itself, and any click while a region is active) and disappears once no window remains behind the placeholder. The Launcher keeps out of the way of unmanaged windows showing through (see [SPECIFICATION-LAUNCHER.md](SPECIFICATION-LAUNCHER.md)).

**Click-through over desktop icons.** Desktop icons covered by a placeholder stay reachable through the same pass-through mechanism (icon plus a small fixed-size band below it for its filename label). In addition to the recomputation triggers above, icon regions follow Desktop changes (icons added, removed, or moved), disk mounts, display changes, and Finder relaunches. Icon move is detected by .DS_Store update file system event.

### Adding and Removing Zones

There are several ways to remove a zone, the main ones being:

- By pressing the blue "×" button on the placeholder window of an empty zone.
- By pressing a keyboard shortcut Control-Cmd-[minus].
- By pressing the Remove Zone key during **Zone Navigation**, which removes the selected zone (see that section).

When the active display has more than one tiling zone, Control-Cmd-[minus] removes one of them. Never remove the zone containing the active (key) window. Among the others, choose one using this priority:

1. Prefer empty zones over occupied zones.
2. Prefer non-targeted zones over the targeted zone.
3. Break any remaining ties by choosing the zone with the highest index.

With just one tiling zone, if the tiled window is active, Control-Cmd-[minus] empties the floating zone on that display.

Removing a zone reindexes the survivors sequentially and re-tiles them. In the single-bar layouts, the survivors take the layout's shape for the new count (higher-index survivors collapse inward). In the both-sides layout, each survivor keeps its side — a zone left alone on its side expands to the full column — except that when a removal leaves both survivors stacked on one side, they re-tile to one per side, lower zone number on the left. If the removed zone contained a window, if no tiling zone remains for it on that display after the collapse, minimize it instead.

Control-Cmd-0 collapses the active display to one tiling zone, as if pressing Control-Cmd-[minus] repeatedly. With a tiled window active, this minimizes every other managed window on that display, including the floating window. (If there is already just one tiling zone, its window also snaps back to the full zone.)

If the currently active (key) managed window is a floating-zone occupant, Control-Cmd-0 collapses that window's display to a single tiling zone (minimizing every tiled occupant on that display) and promotes the floating window into tiling zone 1 on that display. Collapsing expresses focus on this display, so a target that was on it settles on its now-empty floating zone instead of following the move rule to another display; a target elsewhere stays put.

A window in any zone that comes to fill its display's visible area (the display minus the menu bar and Dock, give or take 20 points at each edge), for example through its zoom button, behaves as if Control-Cmd-0 was pressed with that window active.

Control-Command + left-double-clicking a managed window is a mouse shortcut for focusing it and pressing Control-Cmd-0.

The minimum number of zones is 1. In other words, we cannot remove the last zone. The maximum number of zones is 3 in the single-bar layouts and 4 in the both-sides layout.

**Example:** Suppose the user has 2 zones—zone 1 with window A and zone 2 with window B—and wants to remove zone 1. They minimize window A (causing a placeholder to appear in zone 1), then click the blue "×" on that placeholder. Zone 2 becomes zone 1, and window B shifts to fill the left side of the display.

A zone can be added by pressing the global keyboard shortcut Control-Cmd-=. The new zone should be added with the highest index, and it should start out initially empty. The shortcut adds on the layout's add-bar side; in the both-sides layout it fills the right side first, then the left. During **Zone Navigation**, the Add Zone key adds relative to the selected zone (see that section).

Each display also displays an add-zone indicator on each of the layout's bar edges while that side can still take a zone: a vertical pill (≈6 px wide, ≈⅓ display height), vertically centered on that display edge. Add-zone and floating-zone indicators render above the Dock, so when the Dock shares their display edge the indicator — not the Dock or DockMenus — receives hovers, clicks, and drops. Clicking an indicator adds a tiling zone on that side of that display (the new zone gets the highest index):

- Splitting a lone full-display zone puts the new empty zone on the clicked side and moves the existing zone — window and all — to the other side.
- Adding to a side that already holds a zone stacks that side: the existing zone keeps the top slot and the new zone takes the bottom.

Pressing Control-Cmd-Escape clears all zones on the active display and empties the floating zone. If the zones are already empty on the active display, then it resets to a one-zone configuration (just zone 1). After this clear/reset completes, target zone 1 on that display. (When WinShot auto-save is on in either mode, the pre-clear arrangement is captured first when managed windows are present. See [SPECIFICATION-WINSHOT.md](SPECIFICATION-WINSHOT.md).)

Pressing Shift-Control-Cmd-Escape performs the same steps, but works with the display currently holding the mouse pointer.

**Hold to clear and reset:** A quick press clears the display; a 0.5-second hold clears and resets it to one zone. If the display is already clear, either gesture resets it immediately.

**Clearing mid-drag:** While the mouse button is held, as in any drag, Control-Cmd-Escape operates on the display where the mouse pointer is (like its Shift variant), so a drag can clear its destination before the drop.

### Targeting

**Targeting rule:** Exactly one zone (tiling zone or floating zone) is targeted at any moment. Newly created or unminimized windows are always placed into the targeted zone.

**Full-screen pause:** Native macOS and recognized non-native full-screen windows pause Zonogy on their display. No normal Zonogy UI/overlays should appear there (placeholders, Launcher, targeting indicators, add‑zone indicator, zone resize bars, drag overlays, etc). The WinShot chooser is the one exception — choosing an arrangement on a native full-screen display takes it out of full screen (see [SPECIFICATION-WINSHOT.md](SPECIFICATION-WINSHOT.md)). Zones on a paused display are not targetable; when a display enters full-screen mode, retarget using normal rules. (If all displays are full-screen, target display 0 as a last resort to maintain the invariant that one zone is always targeted.)

Native full screen creates another macOS Space, but the intended user's mental model excludes Spaces entirely: managed windows on the first Space are considered "effectively minimized". Consistent with this mental model, switching to another Space on the full-screen display, even deliberately (e.g. by swiping), should return the display to the full screen Space.

When a window is opened or unminimized on a full-screen display, or an existing window on another Space of a native full-screen display is selected or raised:

- **Another display is available:** Place the window into the targeted zone. For native full screen, return the originating display to its full-screen Space.
- **Every display is full-screen:** Keep all displays in full-screen mode. Newly opened or unminimized windows wait until any display becomes available, then follow normal targeting rules. This "deferred placement" simply leaves the window temporarily unassigned (and doesn't try to hide it in any way).

Focus changes do not retarget zones, with the exception of an implicitly targeted floating zone (see **Implicit and explicit floating targets** below). Targeting is otherwise controlled by the rules and shortcuts below, plus a small number of feature-specific options described in the Launcher, DockMenus, and CmdTab specifications.

**Implicit and explicit floating targets:** A targeted floating zone is explicitly targeted while the Launcher is shown, or when the user chose it directly (for example, clicking its bar, Control-Command-clicking its window, or targeting it through keyboard zone navigation) and nothing has retargeted since; otherwise it is implicitly targeted. (Cancelling the Launcher also ends explicit targeting.)

An implicit floating target follows the display of the frontmost window (managed or not). (Zonogy's own windows and windows not yet placed in a zone, ie arriving or unminimizing, do not count.) Only an explicit floating target colors its bar, outlines its window, and flashes.

Opening a document in an application that already has a window shown typically brings that window to the front first, moving an implicit floating target to its display, so the document's window would open there too. To prevent this, when an application coming to the front moves an implicit floating target to another display, its next window opened or unminimized within the settle delay (see **Settle Delay**) goes to the previous floating zone. This does not happen when something shows the user went to the new display explicitly:

- A key or mouse button was pressed after the application came to the front, such as Cmd-N after switching to it.
- The pointer was on the new display when the target moved there. (Clicking the application's window there brings it to the front just as opening a document does.)

README and Preferences present a simpler user mental model: an implicitly targeted floating zone is described as there being no destination zone at all, with new windows going into the floating zone of the display the user is working on.

**Target indicator UI (tiling zones):** If the current target is a tiling zone, that zone renders a slim translucent indicator (≈6 px tall, ≈⅓ the zone width) centered in the margin directly above the zone. When the targeted tiling zone is empty, its placeholder border is highlighted with a bluish tint (see **Placeholders**). When the targeted tiling zone is occupied, an analogous bluish border is drawn over the zone frame, on top of the occupant window, so the destination of the next window is apparent.

**Floating zone indicator UI:** Each display renders a bottom-edge pill indicator for its floating zone (whether it's targeted or not). The indicator sits flush with the true display bottom so edge clicks hit it (when the Dock is on that bottom edge, the indicator sits beneath the Dock's icons in the margin). If that floating zone is explicitly targeted, the indicator is highlighted, and the window in it, if any, is outlined with the same bluish border as a targeted occupied tiling zone. When a floating zone becomes explicitly targeted (or a gesture re-selects it), its indicator briefly flashes (enlarges and settles back to confirm the target), and so does its window's border. This is the floating-zone counterpart to the tiling-zone target change flash.

**Target change flash (tiling zones):** Whenever the targeted tiling zone changes a brief bluish border flash confirms the new target: empty tiling zones pulse the placeholder border; occupied tiling zones pulse their zone-frame border (settling into the persistent border described above). Explicit gestures (Control-Command-click, clicking a placeholder, picking a zone in CmdTab, or releasing zone navigation over an empty zone) flash even when re-selecting the already-targeted zone. Removing a zone likewise confirms the surviving target with a flash. Creating a tiling zone does not flash, even though it can move the target (per the normal zone-creation rule).

**Indicator click behavior:**

- Tiling zone indicator (shown only on the targeted tiling zone): clicking or double-clicking opens the Launcher.
- Floating zone indicator: clicking an indicator that is not explicitly targeted targets that floating zone explicitly; clicking an explicitly targeted indicator opens the Launcher. Double-clicking explicitly targets that floating zone and opens the Launcher.

**Target selection:**

- Clicking a tiling zone placeholder window: target that tiling zone. Double-clicking also opens the Launcher. (Within a placeholder's click-through region, clicks go to the window or desktop icon beneath instead; see **Placeholders**.)
- Control-Command + left-click any point within a tiling zone's bounds targets that tiling zone (showing the target change flash described above), and a click landing on a floating window targets its floating zone explicitly; the gesture is consumed before it reaches the underlying window (dragging instead moves the window; see **Dragging Windows Between Zones**). Double-clicking a managed window this way also collapses its display to one tiling zone (see **Adding and Removing Zones**). Exception: if the topmost window under the click belongs to an app with `disableMouseGestures`, Zonogy does not intercept the click or drag; Zonogy-owned UI (placeholders and indicators) still behaves normally.
- Whenever a tiling zone becomes empty because its window disappears (minimize, close, crash, etc), target that zone. When the window was instead moved into another zone, the move rule below decides targeting; the emptying itself never retargets to the source zone.
- When a new tiling zone is created on a display (including when the display connects or reconnects): always target the lowest-index empty tiling zone on that display.
- Whenever a window is placed into the targeted zone (tiling or floating): retarget using this priority:
  1. Lowest-index empty tiling zone on the same display
  2. Lowest-index empty tiling zone on a different display (tie-break by screen index; lower is preferred)
  3. The floating zone on the same display, or the first floating zone by screen index when that display is paused for full screen (an implicit target; see **Implicit and explicit floating targets**)
- Moving a window from one zone to another (dragging the window itself, Move Focused Window to Target, zone navigation's move key, floating-zone promotions): if the move's source or destination zone was targeted before the move, retarget as if the destination had been targeted and just filled. Otherwise keep the target: a zone uninvolved in the move keeps it.
  - Exception: drag-dropping from DockMenus or Launcher always treats its drop destination as if originally targeted and then filled. (This is because it's hard to do it otherwise when we have to wait for a new window; other drops match for uniformity.)
- If the targeted tiling zone is removed: retarget using the same priority order as above.
- If the targeted destination becomes invalid (zone removed, display removed, etc): repair it using the same priority order as above.

**Targeting shortcuts:**

- Control-Cmd-[backslash]: Toggle Target Zone with Focused Window. The first rule that applies wins:
  1. The targeted zone is a filled tiling zone: re-target as if it was just filled.
  2. A managed window is focused in a non-targeted zone: target that zone.
  3. The targeted zone is a filled floating zone: re-target as if it was just filled.

  Because a floating result of rules 1 and 3 is implicit, the shortcut also serves to release an explicitly targeted floating zone when pressed twice.

  It also works while the Launcher or CmdTab chooser is open — the chooser stays open and re-anchors to the new target. Inside a chooser the retarget is tentative: cancelling the chooser restores the target it started with (and in CmdTab, choosing an already-open window does too).

- Targeting a zone from the keyboard is part of **Zone Navigation** below: releasing the gesture over an empty zone targets it, and the Show Launcher key targets any selected zone.

**Moving the focused window to the target:** Control-Cmd-Return (Move Focused Window to Target Zone) moves the currently focused managed window into the targeted zone (swap if occupied).

### Zone Navigation

Holding Control-Command and pressing a navigation key is a fast, keyboard-only way to act on any zone (excluding displays paused for full-screen): focus its window, target it, move the focused window into it, minimize its window, or add and remove zones. A large translucent blue circle (the same size for every zone) marks the selected zone; a floating zone is represented by the circle's upper half at the floating zone bar. The arrow keys move the circle to the next zone in that direction, and the jump keys jump it straight to a zone or a display (see **Navigation keys** below). How the gesture ends decides what happens:

- **Releasing Control-Command** commits the selected zone. A filled zone's window is focused. An empty zone is targeted, and the Launcher auto-shows per its preference.
- **Pressing the Move Focused Window to Target Zone key (Return) while still holding** moves the currently focused managed window into the selected zone (swap if occupied) and ends the gesture. The key is that shortcut's key.
- **Pressing the Show Launcher key (Space) while still holding** targets the selected zone and opens the Launcher there, ending the gesture. The key is the Show Launcher shortcut's key.
- **Escape** cancels.

While the gesture is held, the Add Zone key (=), Remove Zone key (-), and Minimize Focused Window key (M) act on the selected zone without ending the gesture. Each is its shortcut's key. Add Zone adds a zone and moves the circle onto the new zone (targeting follows the normal zone-creation rule). The new zone joins the selected zone's column when that zone is alone there and its side can hold another zone, otherwise the layout's usual fill order and zone maximum apply. Remove Zone removes the selected zone (if removable), and moves the circle to the zone that takes over its space. The Minimize key minimizes the selected zone's window or removes an empty tiling zone. This is analogous to the normal minimize shortcut but with respect to the selected zone (see "Minimize Active Window" below).

**Navigation keys.** There are two groups, the arrow keys and the jump keys (either can be turned off, both on by default):

- **Arrow keys** step. On a display, presses follow the zone layout: up and down walk a column, with the floating zone bar as every display's bottom-most stop; left and right cross between the columns, staying in the same row. A press past the edge of the layout crosses to the next display in that direction; entering a display from below stops at its floating zone bar first. Since these rules are in general not symmetric, the gesture records the path of arrow presses; pressing in the opposite order follows it backward (a jump starts a fresh path).
- **A, S, D, F** jump to the top-left, top-right, bottom-left, and bottom-right zone of the current display. A zone spanning its column answers to that column's top key; the bottom key stacks a new zone below it if that side can hold another zone, otherwise it selects the spanning zone too. When the display has a single zone, the keys of the side where the layout adds zones add the zone there. The circle moves onto the added zone; as with the Add Zone key, targeting and floating-window promotion follow the normal zone-creation rules. **G** jumps to the current display's floating zone.
- **J, K, L** jump to the first, second, and third display, counted left to right (top to bottom among displays with the same left edge), landing on the zone of that display's most recently used window. A display without windows is entered at the targeted zone if it lies there (else at zone 1).

The jump keys can be changed by the user; the arrows and Escape are fixed, and the borrowed shortcut keys follow their shortcuts. (In the editor a key that can be changed is a white cap and a fixed key a gray one; clicking a borrowed key's cap says which shortcut to change instead.)

The gesture starts from the focused managed window's zone: the first arrow press moves off it, and the jump keys act on its display. When the Launcher is open, or no managed window is focused, the gesture starts from the targeted zone instead (the Launcher anchors to the target, so this is the Launcher's zone): if that zone is filled, the first arrow press selects it in place. A first press with no zone in the pressed direction — or a jump with nowhere to go — selects the start zone in place, so the circle always appears.

The gesture works while the Launcher is open: the Launcher keeps its plain arrow keys, the circle draws above it, and the gesture's commits show, move, or dismiss it per [SPECIFICATION-LAUNCHER.md](SPECIFICATION-LAUNCHER.md). The CmdTab and WinShot choosers block the gesture while visible.

### Floating Zone Behavior

Each display has exactly one floating zone for floating a single managed window over the tiled layout.

When placed into the floating zone, a window is centered and sized to the first available of: its remembered floating-zone size, its current size, or 55% of the display's visible bounds, clamped between 1/3 and 80% of those bounds. If the floating zone is occupied and explicitly targeted (see **Implicit and explicit floating targets**), the incoming window instead takes the occupant's frame; a window that cannot take that size still gets the frame's top-left corner. Dropping a window into the floating zone counts as explicitly targeting it. After placement, the user may freely move/resize it without affecting tiled frames. A floating window that moves to another display becomes that display's floating-zone occupant (swapping places with any window already floating there); when the application itself relocates the window, this rebooking does not retarget.

Zonogy records a window's floating-zone size on first placement and updates it on each user resize in the floating zone. The size survives promotions to tiling zones and is cleared only when the window is destroyed.

Placing another window into the floating zone minimizes the previous occupant, except for moves that swap the two windows (see **Dragging Windows Between Zones** and **Moving the focused window to the target**).

#### Automatic minimization of floating zone occupant

The floating zone occupant is minimized when it becomes *occluded* by an occupied tiling zone (on the same display). (With "Keep floating zone windows always on top" on, tiled windows don't occlude it.) For this rule, test overlap against the tiling zone's frame, not the tiling window's current frame. This means temporary tiling-window geometry changes outside the zone frame (for example, ActiveFit reveal mode) do not increase the floating window's measured occlusion. Ignore tiny overlaps (e.g., window shadows) when computing occlusion.

Defer this minimization while a mouse gesture is in progress: clicking a tiled window to drag it brings that window to the front, and the floating window must stay available as a drop destination for that drag.

#### Promotion to tiling zone

When a tiling zone on a display becomes empty and that display has a floating-zone occupant, promote the floating window into the emptied zone **only if the floating window’s current frame overlaps the emptied zone’s frame**. Exception: If the tiling zone became empty because the user explicitly moved that zone’s window into the floating zone (e.g., by dragging it into the floating zone, by switching its drag to floating mode, or by placing it into the floating zone via the Launcher), do not promote the floating-zone occupant in response to that same emptying event.

When a new tiling zone is created on a display, promote the floating-zone occupant into that zone if its current frame overlaps the new zone's frame (ignoring tiny overlaps). If there is no overlap, the floating-zone occupant stays as is. (When a new zone is created as part of a drag/drop onto the add-zone indicator, do not auto-promote the floating occupant since the dragged window is taking that new zone.)

If an empty-zone placeholder is activated and that tiling zone's frame overlaps the floating-zone occupant (on the same display), promote the floating window into that tiling zone.

With "Keep floating zone windows always on top" on, none of these promotions happen. The user can still move the floating window into a tiling zone, for example by dragging it into an empty zone or onto an add-zone indicator.

### Resizing Zones

#### Resizing Empty or Occupied Zones (via zone resize bars)

Zones are resized by dragging a zone resize bar: a thin white separator located in the margin between zones. This bar is only visible when the mouse hovers over the margin between zones. Dragging it adjusts the layout ratios for the involved zones. During a drag, a dedicated overlay bar tracks the mouse directly (independent of window repositioning) so the bar visual stays smooth even when managed windows lag behind.

There is one vertical resize bar between the two columns, and a horizontal resize bar between the stacked zones of any side holding two zones (so the both-sides layout with 4 zones has three bars; each side's horizontal split adjusts independently).

If an ActiveFit window in reveal mode would overlap a zone resize bar, the bars adapt so they do not interfere with that window: the vertical bar between the columns is shortened or hidden so it stays outside the reveal frame, and a horizontal bar is hidden whenever it would intersect the ActiveFit window. When the window exits reveal mode, the bars return to the normal layout.

If the front-most managed window on a display would overlap a zone resize bar, the bars adapt so they do not interfere with that active window: each bar is shortened (or hidden if fully covered) so it stays outside the front-most window. Ignore small overlaps (e.g., window shadows) when computing these intersections. Recompute these bar adjustments immediately when the active/front-most window changes (including app activation) and after a resize drag completes.

Bars also stay outside Zonogy's own windows (e.g., Preferences, tour, software update) in the same way, no matter the active application.

When the floating zone is occupied on a display, hide the zone resize bars that the floating zone window would overlap. Bars that do not intersect the floating window remain visible. (During an active resize drag, the dragged bar is never hidden by this rule.)

When an unmanaged window has focus on a display, hide all zone resize bars on that display to avoid overlapping the unmanaged window. (Hide-all rather than per-bar avoidance: it would go stale as the unmanaged window moves or resizes, and we avoid AX move/resize subscriptions for unmanaged apps.) The same applies while a managed window's sheet (for example, a save dialog) has focus, since a sheet can be wider than its window and stick out over the bars.
For this rule, unmanaged focus must be confirmed (with retries) as described in [SPECIFICATION-IMPLEMENTATION.md](SPECIFICATION-IMPLEMENTATION.md).

**Pinned resize bar mode:** When a placeholder is activated (e.g. clicked), zone resize bars on that display enter pinned mode (per-display). We still avoid having resize bars that (substantially) overlap any managed window by resizing them, but a bar cannot shrink below the extent of its adjacent placeholder windows or be hidden entirely—placeholder boundaries serve as the minimum visible region for each bar. Pinned mode exits when (1) a managed window becomes active, or (2) the user clicks outside any visible Zonogy-owned window.

#### Resizing Managed Windows

If a zone contains a managed window, resizing that window manually (by dragging its edges) does **not** resize the zone.

By default, a manual resize is temporary: the window detaches from the strict zone frame, allowing the user to see content at a custom size, and then snaps back to the zone dimensions when another managed window on the same display becomes active or when that display's tiling geometry changes (for example, adding/removing a zone or dragging a zone resize bar).

There is an option in Zonogy Preferences called **Sticky Resize** to remember manual tiled-window sizes until that display's tiling geometry changes. With this option enabled, a manually resized tiled window still returns to its normal zone-aligned inactive frame when another managed window on the same display becomes active, but when that same window becomes active again Zonogy restores its remembered manual size instead of the zone size. If zones are resized on a display, clear every remembered manual size on that display. (Clear on a display also if Control-Cmd-0 is pressed, even if there is only a single tiling zone.) Emptying a zone or moving a window to a different zone also clears the remembered manual size for that window. Dropping a tiled window back into its existing tiling zone also clears its remembered manual size.

While the user is dragging a zone resize bar, the rest of the zones should update live so the overall tiling responds immediately to the in-progress resize. When the drag completes, the resized zone and its neighbors should already reflect the final geometry, requiring no additional snap or jump. After the drag completes, run the standard occlusion check for the floating-zone occupant on that display (tiling windows may now occlude it).

### Repositioning and Resizing Window to Zone

When our window manager assigns a window to a zone, the window should be moved and resized to match the zone dimensions.
**Important:** When some windows are resized, they might not actually attain the dimensions requested. For example, a window might have a minimum width, etc. We should *not* keep on trying to resize them in an infinite loop. See below for the relevant ActiveFit feature.

Per-app exception: applications may opt into `doNotResizeWidth`. For those windows, Zonogy still moves them to the zone origin and applies the target height, but preserves the current width instead of attempting to change it. ActiveFit should treat these windows naturally, as though they cannot be resized narrower.

### Dragging Windows Between Zones

Dragging behavior differs between tiled windows and floating-zone (floating) windows: a tiled window's drag starts in tiling mode, and a floating window's in floating mode. In either case, each tap of Control-Command during the drag (pressed and released with no other key) switches the drag mode from tiling to floating and vice versa, as described below. (Note: Control-Command pressed for a shortcut, such as clearing zones mid-drag, doesn't switch the drag mode.)

**Dragging by any part:** Some windows offer little surface to drag them by, so holding Control-Command and dragging from any point of a managed window drags it as if by its title bar. That hold only grabs the window: once Control-Command is released, each tap switches the drag mode as in any drag.

**Tiled window drags:** When the user drags a managed window that is currently assigned to a tiling zone, Zonogy suspends reflows until mouse-up, shows non-interactive overlays for every tiling zone, and highlights the zone under the mouse cursor. The drop target is whichever zone (tiling or floating) currently contains the cursor; if no zone contains it, no zone is highlighted. Dropping onto an empty zone moves the window there; dropping onto an occupied zone swaps the two windows (across displays if needed). If the system cannot determine a drop target—either because the cursor is outside every zone or because the prospective target disappears mid-gesture—we cancel the drop and push the dragged window back through the normal placement pipeline.

If the source app destroys the dragged window mid-gesture (e.g., Chrome tab merges), we immediately tear down drag overlays and defer placing the replacement window until the app finishes creating it.

If a tiled window is dropped onto a floating zone indicator, treat it as a drop into that display's floating zone. During the drag, the floating window gets an overlay like a tiling zone's, which highlights together with the floating zone indicator when the mouse is over either.

**Floating-zone window drags:** In floating mode, the drag merely repositions the floating window (no zone overlays), except when the cursor is over an empty tiling zone (placeholder): in that case, the drag shows zone overlays and highlights the empty zone as a drop target. Dropping onto the empty zone places the window there. Moving the cursor away from the empty zone (or over an occupied zone) reverts to normal repositioning.

In tiling mode, a floating window's drag uses the full zone overlay + drop pipeline for occupied zones, but the behavior is inverted for empty zones: there it merely repositions the floating window (no drop), so a floating window can be kept floating over an empty zone. Dropping onto an occupied tiling zone uses the usual replace pipeline, except that if the drop displaces an occupied window, the displaced window is minimized (it does not swap back into the floating zone).

In floating mode, a tiled window's drag moves it into the floating zone immediately (taking its remembered floating-zone size if it has one, at most 80% of the display's visible width and height), and the drop leaves it floating, even over an empty zone. Switching back to tiling mode cancels the conversion and resumes the tiled drag. Targeting resolves only when the drag ends (see **Targeting**), so a cancelled conversion leaves the target untouched.

If a window is dragged and dropped over an add-zone indicator ("new zone" pill), we immediately add the zone on that indicator's side and place the dragged window into it (works for both tiled and floating-zone drags). During tab tear-out flows (e.g., Chrome creating a fresh window mid-drag), keep the original zone's occupant intact until the new window lands in the newly created zone.

### Drag and Drop on Placeholder Windows and the Add-Zone and Floating Zone Indicators

Placeholder windows and the add-zone and floating zone indicators accept external drops so the user can route content directly into a zone.

Dragging external content over an empty-zone placeholder shows the same blue zone-overlay UI used for tiled-window drags, with that placeholder's zone highlighted.

Holding Control-Command during an external drag over an **occupied** tiling zone (or empty-zone placeholder, or floating window) temporarily promotes that gesture into the same full-display zone-overlay UI used for tiled-window drags. Dropping onto an occupied tiling zone in this mode first empties that zone by minimizing its current occupant, then treats the drop exactly as though it landed on that zone's empty placeholder window. Dropping onto a floating window instead treats the drop exactly as though it landed on that display's floating zone indicator, without minimizing the floating window first, so that a new window opened for the item takes over its frame. Exception: if the source app that began the drag has `disableMouseGestures`, Zonogy does not promote/intercept that Control-Command external drag; normal placeholder/add-zone behavior still applies.

Holding Shift during an external drag makes placeholders let the drag pass through to whatever is beneath them. This allows, for example, moving a desktop icon to a spot covered by a placeholder, where the drop would otherwise open the file in that zone.

**Files:** When a file is dropped on a placeholder window, immediately target that placeholder's zone and pass the file to the system default application (Launch Services "open"). Dropping on an add-zone indicator first creates the new zone on that indicator's side and targets it, then opens the file the same way. Dropping on a floating zone indicator targets that floating zone and opens the file the same way.

**URLs:** Accept pasteboard URLs (including custom schemes such as `message:`) on placeholder windows and the add-zone and floating zone indicators. Targeting behavior mirrors the file path above. After targeting, open the URL with its default handler unless it is an HTTP(S) link.

**Web links:** For HTTP and HTTPS links, determine the default browser, create **a new window** in that browser, and load the URL there instead of invoking the generic opener. We currently support Safari, Chrome, Firefox, and Edge for the new-window automation.

### Clicking and Dragging Notifications

Zonogy intercepts clicks on macOS notifications, so that a window unminimized by the click appears directly in the targeted zone (see **Unminimize after a notification click** in [SPECIFICATION-IMPLEMENTATION.md](SPECIFICATION-IMPLEMENTATION.md)).

A notification can also be dragged onto a zone, like a Dock icon. Dropping it targets that zone and opens the notification as clicking it would.

### Minimize Active Window

Pressing Cmd-M minimizes the currently active/key window. This overrides any app-specific behavior for this shortcut to ensure consistent window minimization across all applications. **Exception**: When the Launcher is visible, Cmd-M (or Cmd-W) removes the targeted zone instead; see SPECIFICATION-LAUNCHER.md. (The big picture of this behavior is that we can use Cmd-M for two purposes: to minimize a window and to remove a zone.)

Pressing Control-Cmd-M performs a cursor-targeted action:

- If there is a managed window under the mouse pointer, minimize that window using the same behavior as the Cmd-M override (including zone removal, placeholder creation, and exiting ActiveFit reveal mode if applicable).
- Otherwise, if the mouse pointer is over an empty zone's placeholder, remove that zone.

**Hold to minimize and remove the zone:** When either shortcut minimizes a tiled window, holding it for 0.5 seconds also removes that window's zone.

### Application Hide

When an app is hidden (via MacOS's Cmd-H or any hide action), treat every currently unminimized managed window of that app as if it were minimized by the user. This means the same downstream behavior should occur. Zonogy minimizes these windows while the app is hidden (unhiding it first would show them for a moment), then unhides the app after [checking the minimizes](SPECIFICATION-IMPLEMENTATION.md#retry-mechanisms-tied-to-accessibility), so the app does not stay hidden.

Zonogy treats an app it finds hidden the same way: at startup, and when an unminimized window of a hidden app first appears (in an app launched hidden, for example).

### Startup

- **Initial target:** Tiling zone 1 on the primary display. After seeding completes, if no empty tiling zone exists anywhere, target the floating zone on the primary display instead.
- **Initial focus:** The window in tiling zone 1 on the primary display, if there is one, so launching Zonogy leaves a predictable window active. A primary display paused for full screen is left alone. When the tour opens at launch, it is active instead.
- On launch, Zonogy seeds tiling zones per display. The initial zone count on each display equals the number of unminimized windows on that display (minimum 1, up to the zone layout's maximum); extra windows are minimized. Floating zones start empty.
- Windows are assigned to zones in zone-index order by selecting the remaining window whose bounds overlap the zone the most (falling back to the left-most window if nothing overlaps).

## Special Features

### ActiveFit: Active Overflow Reveal for Key Windows

Some applications refuse to shrink below their minimum width/height, which means the standard zone-aligned frame can spill off-screen when the window lives in a zone away from the display's top-left corner. This is acceptable while the window is inactive, but when the user activates that window it must be temporarily repositioned so the entire frame fits within the display's visible bounds.

**Terminology:**

- **ActiveFit rest mode**: The window's top-left corner is anchored to the zone origin (with margins). The window may overflow off the right or bottom edge of the display — this is the normal/default state when the window is *not* the active/key window.
- **ActiveFit reveal mode**: The window is shifted left and/or upward so the entire frame fits within the visible display bounds. This state is entered when the window *becomes* the active/key window and qualifies for ActiveFit.

**Implementation requirements:**

1. ActiveFit applies to windows in any tiling zone except the zone at the display's top-left corner. (The exception is because reveal shifts move left/up, so that zone's window cannot be helped. In the right-bar layout the exempt zone is zone 1; in the left-bar layout it is zone 2, the top-left zone. A single full-display zone is always exempt.)
2. Determine the candidate active size for the window. Normally this is the window's actual *post-resize* size after the standard zone-aligned move/resize. However, if the Sticky Resize option is enabled, and this zone has a remembered manual size for its current occupant, use that remembered size instead. A window the user has manually resized likewise keeps its custom size as the candidate until it snaps back. Anchor the candidate size to the zone's content origin (after margins) and determine whether the resulting predicted frame would extend beyond the display's visible bounds (allow a ≤1 px tolerance). If it would, the window qualifies for ActiveFit.
3. When a qualifying window becomes the active/key window, enter **reveal mode**: first apply the candidate active size (zone size or remembered manual size), then shift it left and/or upward just enough for the full frame to sit inside the display's visible bounds. Do not shrink the window; this translation may cover neighboring zones temporarily. If the mouse button is still down when the window becomes active, wait for its release: applications can undo a reveal made while the click that activated the window is still held (e.g. if click is in draggable area).
4. Reveal mode ends — and the window returns to **rest mode** (moved back to its normal zone-anchored position so other zones reclaim their space) — when another managed window on the same display becomes active, or when the revealed window leaves its zone, is minimized, or closes. (Focusing a window that Zonogy does not manage does not end reveal mode.) Displays are independent: each display can have its own revealed window, and activity on one display shouldn't change another display's reveal state.
5. ActiveFit adjustments should not fight the main zone-sync loop. While a window is in reveal mode, zone sync must skip reapplying the normal frame for that specific zone so the temporary positioning is preserved until it exits reveal mode.
6. Attached sheets count as part of the window. A sheet (for example, a save dialog) can be wider than its window and stick out past the display edge even when the window itself fits its zone, so the overflow check and the reveal shift include the sheet. Clicking a sheet counts as activating its window.

This behavior makes oversized right-column windows usable without permanently disrupting the zone layout. The user-facing name of this capability is **ActiveFit**.

### UnderCovers Mode

When a display has exactly one (empty) tiling zone, its placeholder shows a blue "⌄" button instead of "×". Clicking "⌄" closes that display's placeholder window but keeps zone 1 logically present so Zonogy can still target it. In this UnderCovers state, unmanaged windows and desktop icons can surface. Target indicators remain visible and work normally. If the Launcher is open, dismiss it when entering UnderCovers so it doesn't cover the desktop.

This per-display UnderCovers state ends (and the normal placeholder reappears) when any of the following occurs on that display:

- A managed window is about to be placed into tiling zone 1.
- A zone is added.
- A zone is removed (including clear/reset variants).
- The "minimize window or remove zone at cursor" shortcut is used.

When UnderCovers is active, the first add-zone action on that display just exits UnderCovers without changing the zone count; subsequent adds behave normally.

### Display Management

**Active display determination:** If the mouse pointer and `NSScreen.main` are the same display, that display is active. Otherwise, choose between the pointer display and `NSScreen.main` by preferring the one that currently holds the targeted zone. (`NSScreen.main` returns the display containing the key window, or the primary display if no key window exists.)

**Independent zone management:** Each display maintains its own set of zones (1-3 per display). Keyboard shortcuts for adding/removing zones (`Control-Cmd-=` and `Control-Cmd-[minus]`) operate on the currently active display only.

**Display detection:** Matches Amethyst: calculate each window's frame overlap with every display via `CGRectIntersection` and choose the display with the largest intersection area (fall back to the origin-containing display if no overlap).

**Display removal:** When a display is disconnected or otherwise disappears from `NSScreen.screens`, minimize every managed window that was on that display (instead of reassigning it to another display). A native full-screen window leaves full screen first, since it cannot be minimized. Close any placeholders tied to the removed display. The display's WinShot snapshots move to the neighboring display until it returns (see [SPECIFICATION-WINSHOT.md](SPECIFICATION-WINSHOT.md)).

**Recapture after display/wake events:** After display topology changes or wake-from-sleep (see `SPECIFICATION-WAKE.md`), Zonogy runs a recapture pass. This pass captures any previously unseen windows. It also places tracked windows that are unminimized and not currently in any zone (tiled or floating), but only if that same recapture pass revalidated the window as live; stale tracked records are not placed. The pass also handles windows found off their zone's display (see below).

**Windows off their zone's display:** A window can spuriously end up on another display without the user dragging it there, for example when displays reattach. So Zonogy checks after display changes, after wake, and whenever something other than the user moves a window (see **User vs programmatic move/resize attribution** in [SPECIFICATION-IMPLEMENTATION.md](SPECIFICATION-IMPLEMENTATION.md)): a window found entirely off its zone's display returns to its zone if it is tiled, and is minimized if it is in the floating zone.

### WinShot Snapshots

For the snapshot save/restore feature (Control-Cmd-Tab chooser, Control-Cmd-/ to save), see **[SPECIFICATION-WINSHOT.md](SPECIFICATION-WINSHOT.md)**.

## Implementation Details and Accessibility API Workarounds

For implementation details (destroyed window detection, floating zone protection, notification suppression) and accessibility API workarounds (retry mechanisms, subrole handling, async unminimize), see **[SPECIFICATION-IMPLEMENTATION.md](SPECIFICATION-IMPLEMENTATION.md)**.

## Launcher

For the application launcher and window switcher feature (Control-Command-Space), see **[SPECIFICATION-LAUNCHER.md](SPECIFICATION-LAUNCHER.md)**.

## DockMenus

For DockMenus (hover/click integration with the macOS Dock), see **[SPECIFICATION-DOCKMENUS.md](SPECIFICATION-DOCKMENUS.md)**.

## CmdTab

For the CmdTab window switcher feature, see **[SPECIFICATION-CMDTAB.md](SPECIFICATION-CMDTAB.md)**.

## Highlight Color and Opacity

Zonogy draws its desktop overlays (placeholders, target indicators, add-zone and floating zone indicators, the border over a targeted occupied zone, zone overlays during drags, the zone-navigation circle, and zone resize bars) in white and a highlight color, blue by default. Preferences → General sets:

- **Highlight color:** any color, picked from a color well.
- **Opacity:** a scale from 25% to 150% (default 100%) that multiplies every opacity in these overlays, white parts included, so they become subtler or bolder without changing their relative look. Opacities cap at fully opaque.

A reset button, shown while either setting differs from its default, restores both.

Selection highlights in Zonogy's own panels (Launcher, CmdTab, DockMenus, WinShot chooser) follow the macOS accent color instead.

## Settle Delay

Preferences → General sets the settle delay ("Treat changes as intentional after N seconds", default 2 seconds). Zonogy treats a change as temporary until it has lasted this long. In particular, the worry is apps temporarily bringing forward a window other than the one you want, such as an existing window when you open a document.

- **WinShot auto-save:** with "after every change", an arrangement is saved only once it has lasted this long (see [SPECIFICATION-WINSHOT.md](SPECIFICATION-WINSHOT.md)).
- **Implicit targeting:** when an application coming to the front moves an implicit floating target to another display, its next window opened within this time still goes to the previous floating zone (see **Implicit and explicit floating targets**).
- **Drops into a floating zone:** when a drop into an occupied floating zone opens a window, the application may first bring forward an existing tiled window over the floating window, which would minimize it. So that minimization waits this long after a drop, letting the new window replace the floating window. (If we just remembered the frame without a timer, we wouldn't know whether to reuse the frame or recenter.)

## Menu Bar Menu

Zonogy runs from a menu bar icon, and that menu is where the app's own commands live: the running version and build number, then "Check for Updates..." (see **Software Updates**), "Preferences...", "Inspect Frontmost Window..." (see **Preferences → Exceptions**), "Clear All Snapshots" and "Save Snapshot" (see **WinShot Snapshots**), a "Help" submenu, and "Quit Zonogy".

The Help submenu holds the About panel, the tour, the repository link, and two ways to send feedback, one public and one private:

- **About Zonogy** shows Zonogy's icon, version, build number, commit hash, and copyright. Its Acknowledgements button shows credits and the license of Sparkle, which Zonogy ships for software updates.
- **Zonogy Tour...** opens the tour, which walks through granting permissions and Zonogy's main features. It also opens by itself on first launch.
- **GitHub** opens the Zonogy repository in the default browser.
- **Feedback on GitHub...** opens a new issue on the repository.
- **Feedback by Email...** opens the default email app with a new message to the maintainer and a prefilled "Zonogy Feedback" subject.

## Software Updates

Zonogy updates itself with Sparkle, the widely used update framework for Mac apps distributed outside the App Store. Sparkle reads the update feed attached to the latest GitHub release. (The check fetches only that feed; nothing about the user or system is sent.) Every update needs the user's approval. The process for publishing a release is documented in [SPECIFICATION-RELEASE.md](SPECIFICATION-RELEASE.md).

- **Manual checks:** Choosing "Check for Updates..." checks immediately and reports the result.
- **Automatic checks:** When "Automatically check for updates" is enabled in Preferences → General (default on), Zonogy checks once a day.
- **Update alert:** Shows the release notes and offers "Install Update", "Remind Me Later", and "Skip This Version". Installing downloads the update, verifies its signature, replaces the app, and relaunches Zonogy; macOS permissions carry over. "Remind Me Later" closes the alert until a later check.
- While an update alert is open, the "Check for Updates..." item reads "Update Available (version)..." and choosing it brings the alert forward.
- **Skipping:** "Skip This Version" stops automatic checks from offering that version; a later release triggers normally. A manual check still offers a skipped version.
- **Version order:** Updates are ordered by build number (the commit count stamped at packaging), so each release supersedes the previous one, betas included.

## Patching Dock (Experimental feature)

Patching Dock requires partially disabling System Integrity Protection (SIP), with the same setup as yabai, on a compatible Apple Silicon Mac running macOS 27. The "Experimental" Preferences tab links to a page that explains the [features](../docs/experimental-features.md) and their [setup](../docs/experimental-features.md#setup).

By patching the Dock process, Zonogy offers two features, each a sub-option of "Patch Dock" in the "Experimental" Preferences tab:

- "Disable minimize and restore animations system-wide": windows minimize and restore instantly in every application.
- "Keep floating zone windows always on top": a tiled window stays below the floating window, even when clicked (see **Floating zone windows always on top**).

Patching is off by default. Turning on "Patch Dock" asks for administrator approval and then loads the patch into Dock. Currently, only a Dock restart removes the patch, so turning "Patch Dock" off restarts Dock. Quitting Zonogy restarts the Dock and removes the patch, unless "Keep Dock patched after quitting (until Dock restarts)" is on. (Quitting to install an update always keeps the patch, because a Dock restart would unminimize every window.)

For more about the patch, including what happens when Dock restarts or does not respond as expected, see its [README](../Native/DockPatch/README.md).

### Floating zone windows always on top

With "Keep floating zone windows always on top" on, the window in each floating zone stays above tiled windows. macOS stacks windows by layer first (normal windows, floating panels, menus, and so on), and then by sub-layer within each layer. Zonogy keeps tiled windows in the normal layer but moves them to a lower sub-layer, as [yabai](https://github.com/asmvik/yabai) does for its tiled windows. The floating window is therefore no longer minimized for being covered (see **Automatic minimization of floating zone occupant**). (Note: raising the floating window to a higher layer instead would work less well: its own sheets would open behind it.)

Windows that Zonogy doesn't manage, such as dialogs, stay above tiled windows. A tiled window's sheets share its lower sub-layer, so a floating window that overlaps them covers them.

The floating window also no longer moves into a tiling zone because it overlaps one (see **Promotion to tiling zone**).

Turning the sub-option off, or quitting Zonogy, returns tiled windows to the normal sub-layer.

## Developer Tools

### Debug Preferences

Zonogy Preferences includes a **Debug** tab with several independent debug toggles, all **off by default**:

- Show Dock debug rectangle
- Show full-screen debug rectangles
- Show notification debug rectangles
- Show placeholder pass-through holes
- Disable pre-position of minimized windows prior to unminimize
- Disable native macOS tab handling
- Show the floating zone used when no zone is the destination
- Disable Launcher match underlining

Changes apply immediately while Zonogy is running.

The "Show notification debug rectangles" toggle outlines in green each notification that Zonogy detects, to help debug pre-positioning after a notification click (see **Unminimize after a notification click** in [SPECIFICATION-IMPLEMENTATION.md](SPECIFICATION-IMPLEMENTATION.md)).

The "Show placeholder pass-through holes" toggle paints the placeholder's normally imperceptible click-catching interior at a visible opacity, so the pass-through holes over covered windows and desktop icons (see **Placeholders**) stand out as clear cut-outs.

The "Disable pre-position…" toggle suppresses the optimization that moves a minimized window to its destination zone frame before it is unminimized. When the toggle is on, the window is positioned only after it is unminimized, which can be useful for debugging pre-position-related issues.

The "Show the floating zone used when no zone is the destination" toggle tints the implicitly targeted floating zone's indicator red (see **Implicit and explicit floating targets** under **Targeting**).

The "Disable native macOS tab handling" toggle turns off the native-tab behaviors — the tab-switch frame wait and replacement, the tab-close rebind to a surviving sibling, and the last-tab merge collapse — so native-tab candidates are treated like ordinary separate windows (and closing a tab empties its zone even when other tabs of that window remain).

### Debug Logging

Zonogy logs through the macOS unified logging system (subsystem `com.dsemeas.zonogy`) and writes log files only on request: the log file and the time-travel capture described below. Each line is logged at one of three levels, which macOS retains differently:

- The normal trace is at level Info, which macOS holds in memory only and purges as its buffers fill (minutes).
- Events worth finding later are at the Default and Error levels, which macOS keeps on disk until its store is full (days-weeks): unexpected failures (a minimize the application rejected, a shortcut that could not be registered) and countable events such as accessibility calls that took too long (category `SlowAX`).

Window titles and the files and links the user opens through Zonogy appear in the log as `<private>` unless the Debug tab's "Include window titles and file names in the log" toggle (off by default) is on. This keeps what the user is working on out of a log that other software can read and that may be attached to a bug report.

Read it with the `log` command in Terminal. It shows Default and above unless the info option is given, so drop `--info` to see only the persisted levels:

- Live trace: `log stream --level info --predicate 'subsystem == "com.dsemeas.zonogy"'`
- Recent trace: `log show --last 5m --info --predicate 'subsystem == "com.dsemeas.zonogy"'`

(Zonogy logs nothing at the Debug level, so `--debug` adds nothing.)

The Debug tab shows this information and the log files' locations.

### Log File

The Debug tab's "Save the log to a file" toggle (off by default) appends every line, at all levels, to `/tmp/zonogy-debug.log` as it is logged, in the same format as the time-travel log. A day after the file was started, it becomes `/tmp/zonogy-debug-previous.log` (replacing the previous one) and a new file begins, so the two together always hold the last one to two days. (Retiring a whole file, rather than trimming old lines one by one, keeps this cheap.) Relaunching Zonogy or turning the toggle off and on keeps filling the current file. A line naming the Zonogy version marks each point where writing began, and another marks where the toggle was turned off.

### Time-travel Debug Logging

When I am running Zonogy and notice incorrect behavior, I should be able to press "Control-Command-z". This keystroke should be intercepted by Zonogy and not passed to other apps. When the shortcut is invoked, we save the *last 60 seconds of the log prior to the invocation of the shortcut*, at all levels, to `/tmp/zonogy-debug-time-travel.log` to help us debug the problem. A capture never reaches back past the previous capture, so pressing "Control-Command-z" twice within a short time window saves only the log *between* the two presses. After a successful save, Zonogy briefly shows "Time travel log saved" notification.

Time-travel log capture via the keyboard shortcut should always be available and does not depend on any Debug tab toggle.

### Sleep/Wake State Recovery

The sleep/wake behavior and recovery pipeline are specified in `SPECIFICATION-WAKE.md`. This main specification only references it at a high level; all detailed rules, timing, and edge cases for sleep/wake live in that dedicated document.

### External Tool: `winmanmon`

For debugging purposes, it may be useful to see where all the windows are, whether they are minimized or not, and obtain other information about them. This can help us debug, for example, whether the window was successfully moved to its zone location. This is enabled by the following `winmanmon` command line tool, which displays for each window:
    - Application bundle identifier (e.g., "com.apple.Dictionary")
    - Accessibility Window ID (`CGWindowID`)
    - Title (may be empty)
    - Display
    - Dimensions (x, y, width, height)
    - Is minimized? (T/F)
    - Subrole (e.g., kAXStandardWindowSubrole, kAXDialogSubrole)
    - isMovable (T/F) - whether window position can be modified
    - hasZoom (T/F) - whether window has a zoom button

(Certain applications and types of windows that we don't care about are excluded.)

The tool is available in the shell path.

The `--help` argument explains the functionality.

The source code of winmanmon is also useful to us to understand how to efficiently read important properties of windows such as whether they have a zoom button, its subrole, and whether it is movable, etc.

## Configuration

Zonogy uses a single user-editable configuration file, seeded from bundled defaults on first launch.

### Configuration Loading

1. **Bundled defaults** – `Resources/defaults.json` is included in the app bundle and provides sensible defaults for common applications.
2. **User config** – `~/Library/Application Support/Zonogy/config.json` is the active configuration file.

On launch, if the user config file does not exist, it is created by copying the bundled defaults. The user config is the single source of truth—users edit it directly to customize behavior. On later launches, any default exception rule the user config has not received yet is added to it, unless the config already has a rule for that bundle identifier. The config lists the bundle identifiers whose default rules it has received in `offeredDefaultExceptions`, so a rule the user removes is not added back.

Zonogy rereads the user config whenever Preferences or the Inspect Frontmost Window panel opens, so direct edits take effect then. A missing file is recreated as on launch. A file that fails to decode, such as one with a typo, leaves the configuration in effect rather than dropping every exception.

### Preferences → Exceptions

Add an entry by choosing a running app or typing a bundle identifier (see **Bundle identifier patterns** below); the bundle identifier stays editable. Each entry shows the installed app’s icon, or the number of apps it covers if there are several.

**Ignore this application altogether** disables the other exception controls for that app without clearing their settings.

Changes to the exceptions apply at once. When a change makes an app or one of its managed windows fail a check it passed (because the app is now ignored, say), Zonogy stops managing the affected windows: they stay where they are, and their zones empty without opening the Launcher. Windows that a change lets Zonogy manage are captured the next time Zonogy checks their app, such as when it becomes active.

"Inspect Frontmost Window..." in the menu bar opens a panel that follows the frontmost window (polling 0.5s). It says whether Zonogy manages the window and, when it can read the window's attributes, lists every check Zonogy makes of the window and its app, with the value it read and whether it passes. The frontmost window is marked with a red outline, since the frontmost window can be one the user doesn't expect.

From the panel, "Edit Exception" button opens the corresponding entry in Preferences -> Exceptions: the app's, else that of the pattern covering it, else a new one. (Preferences and the panel open side by side.) When exceptions would let Zonogy manage the window, "Add Exception" button adds them to the entry for the app's bundle identifier, creating one if needed (with the settings of a pattern covering the app, if any), and manages the window; the panel describes each change and points out any that undoes one of the app's exclusions. A window can pass every check yet not be managed, because it failed one when Zonogy last checked it, such as a window that has since grown taller. "Manage Window" button puts such a window in a zone immediately.

### File Schema

```json
{
  "ignoredBundleIdentifiers": [
    "com.example.App",
    "org.example.OtherApp"
  ],
  "deriveBundleIdFromPathForProcesses": [
    "java"
  ],
  "bundleExceptions": [
    {
      "bundleIdentifier": "com.example.HelperApp",
      "ignoreActivationPolicy": true,
      "ignoreZoomButtonRequirement": true
    }
  ]
}
```

Fields:

- `ignoredBundleIdentifiers` – optional array of bundle identifiers with **Ignore this application altogether** selected. Zonogy never captures or manages these apps’ windows.
- `deriveBundleIdFromPathForProcesses` – optional array of executable names (process names) for which Zonogy derives the bundle identifier by walking up the executable path to find a containing `.app` or `.bundle` directory and reading its `Info.plist`. Useful for Java apps (e.g., Minecraft) where the `java` process is launched from within a JRE bundle but macOS doesn't report a bundle identifier. The default configuration includes `"java"`.
- `bundleExceptions` – optional array of per-application exception rules. Each object has:
  - `bundleIdentifier` – the app's bundle identifier (e.g., `"com.apple.Dictionary"`), or a pattern (see below).
  - `ignoreActivationPolicy` – when `true`, Zonogy ignores the app's `NSApplication.activationPolicy` check and may manage helpers/accessory apps that are not `.regular`.
  - `ignoreZoomButtonRequirement` – when `true`, Zonogy does not require the app's windows to expose a zoom button.
  - `requireActiveZoomButton` – when `true`, a window's zoom button must be enabled (not grayed out) for Zonogy to manage it. (Has no effect when `ignoreZoomButtonRequirement` is `true` and the window has no zoom button at all.)
  - `ignoreHeightRequirement` – when `true`, Zonogy does not require the app's windows to be at least 250px tall.
  - `manageNonStandardWindows` – when `true`, Zonogy manages this app's windows even when they report a non-standard accessibility role (e.g., `AXUnknown`) or subrole (e.g., `AXDialog`) instead of the usual `AXWindow` / `AXStandardWindow`. The remaining criteria (movable, zoom button, height) still apply. Useful for some Adobe apps.
  - `disallowEmptyTitleWindows` – when `true`, Zonogy ignores windows with empty titles from this app. By default, empty-title windows are managed.
  - `hasMainWindow` – preferred-window rule for Launcher and DockMenus when a running app has managed windows: `true` prefers the app's main window, the one with the lowest `CGWindowID` (see **Window Placement** in [SPECIFICATION-LAUNCHER.md](SPECIFICATION-LAUNCHER.md)).
  - `snapToZoneOnSelfResize` – when `true`, if the app resizes one of its tiled windows internally (e.g., a panel opening/closing), Zonogy immediately snaps the window back to the zone frame. (User edge-drag resizes still follow the manual-resize behavior described above.)
  - `doNotResizeWidth` – when `true`, Zonogy preserves the window's current width during zone-aligned moves/resizes instead of attempting to apply the zone width. Height and position still update normally.
  - `disableMouseGestures` – when `true`, Zonogy does not consume that app's gesture-modifier (default Control-Command) click targeting, window dragging by any part, or external-drag promotion/interception; the app receives those gestures normally instead.
  - `excludedWindowTitles` – array of window titles to exclude from management. Windows with titles exactly matching any string in this list will be ignored.
- `offeredDefaultExceptions` – maintained by Zonogy (see **Configuration Loading** above).

**Bundle identifier patterns:** In `ignoredBundleIdentifiers` and `bundleExceptions`, a bundle identifier ending in `*` covers every app whose bundle identifier starts with the text before the `*`, such as `com.adobe.PremierePro*` for every version of Premiere Pro. An app covered by several entries follows only the most specific one, both for whether it is ignored and for its exceptions: the entry with its own bundle identifier, else the longest pattern. This way an entry for one app can exempt it from a pattern.

For every window it checks, Zonogy logs each criterion's outcome and any exception that decided it. These logs, combined with `bundleExceptions`, should be used to decide when a “weird” app needs a tailored exception. Unknown fields in `bundleExceptions` objects should be ignored so the schema can evolve without breaking existing configs.
