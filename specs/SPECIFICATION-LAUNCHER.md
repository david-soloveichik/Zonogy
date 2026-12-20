# Zonogy Launcher

This specification describes the Launcher feature for Zonogy - a window switcher and application launcher that integrates with Zonogy's zone-based window management.

## Overview

The Launcher provides a quick way to switch between windows or launch applications, with the launched/selected window being placed into the targeted zone. The Launcher appears as a floating overlay over the currently targeted zone.

For the purposes of this spec, a window on another Space of a display with a full-screen window counts as minimized (in particular, as not placed in a zone), and the full-screen window itself is left out of its app's managed windows; see **Full-screen pause** in [SPECIFICATION.md](SPECIFICATION.md).

## Activation

The Launcher opens via:

- **Control-Command-Space** (opens the Launcher; if Launcher is already open, pressing the shortcut again toggles targeting between the originally targeted destination for this Launcher session and the zone containing the currently active managed window at that keypress, while keeping the current Launcher query/mode intact), configurable in settings alongside other Zonogy shortcuts
  - When the `Launcher keyboard shortcut targets zone with active window` targeting preference is enabled (default off), the first shortcut press uses that same active-window retarget behavior before opening the Launcher. When disabled, the first press opens on the current target and the toggle behavior begins on the second shortcut press.
  - Exception: if CmdTab is visible when the shortcut is pressed, CmdTab is dismissed and Launcher opens on CmdTab's current target without any further retarget. CmdTab's retarget session (if any) is inherited by the Launcher so a subsequent Launcher cancel restores the pre-CmdTab target under the usual rules.
- Clicking the **search pill** on any placeholder window (targets that zone and opens the Launcher, even if already targeted)
- Pressing the **Show Launcher key during zone navigation** — targets the selected zone and opens the Launcher there (see the main specification's **Zone Navigation**)
- **Automatically** when:
  - A tiling zone becomes empty (window closed, minimized, or moved away).
    Note: By targeting rules in the main spec, this implies that the zone becomes targeted.
    Big picture: Besides allowing the user to quickly choose another window, this behavior also allows the user to press Cmd-M twice (or Cmd-M then Cmd-W) to minimize the window and remove its tiling zone.
    For keyboard-initiated minimize of a tiled window (Cmd-M and Control-Cmd-M), and for Clear Zones (Control-Cmd-Escape on a display whose tiling zones aren't already all empty), the retarget and Launcher auto-show fire synchronously with the keystroke rather than after the AX miniaturize notifications arrive, so the Launcher appears immediately.
    (See "Accessibility API Workarounds" section below.)
  - After a zone is added, unless a drop onto the add-zone indicator created it (what was dropped takes that zone).
  - Zone navigation is released over an empty zone, tiling or floating (targeting it).
- **Covered unmanaged windows:** The Launcher does not auto-show where it would cover an unmanaged window in an empty tiling zone: there the placeholder's pass-through holes (see **Click-through over covered windows** in the main specification) let the user interact with the window. Explicit opens are honored regardless.
  Popovers and other unmanaged windows attached directly to a managed window count as part of it, and they neither block an auto-show nor dismiss the Launcher. This is because Cmd-M and Clear Zones try to show the Launcher immediately and the unmanaged popover would otherwise trigger the above rule.
- **Zone removal behavior:** When Launcher is open and the zone is removed: If another empty, tiling zone becomes targeted, then keep the Launcher open. Otherwise, dismiss the Launcher.
- **Targeting invariant:** If the Launcher is visible, it is always anchored to the *current* targeted destination. On target changes it re-centers to the new target when it is an empty tiling zone or the floating target; otherwise it dismisses. A floating zone it is shown at is always explicitly targeted (see **Implicit and explicit floating targets** in [SPECIFICATION.md](SPECIFICATION.md)).
  Exceptions to dismissal on occupied-target: the Launcher shortcut's toggle retarget (above), and gestures that explicitly open the Launcher on a zone of the user's choosing even when it is occupied (Control-Command-double-click, zone navigation's Show Launcher key).

## Dismissal

The launcher dismisses when user:

- Presses Escape
- Activates an item (Enter on selection or double-click)
- Completes a row drag-and-drop
- **Target restoration:** A retarget made while the Launcher is open — pressing the Launcher shortcut again, or the "Toggle Target Zone with Focused Window" shortcut — is tentative. It commits if you activate an item, complete a row drag, or move the target yourself (e.g. releasing zone navigation over an empty zone, or Control-Command-clicking a zone); otherwise, cancelling (Escape, an outside click, a cancelled row drag, or switching to another window) restores the target the Launcher started with; a floating zone comes back implicit, following the frontmost window's display.

Further, we don't want to steal focus from the user's intended key/active window (recall Launcher is floating frontmost and grabs keyboard input).
So the launcher automatically dismisses when:

- User clicks outside the launcher window
- The targeted destination changes to an occupied tiling zone (to avoid showing the Launcher for non-empty zones)
- Focus shifts to a managed window in a tiling or floating zone (so the user can interact with it) — including zone navigation focusing a window, which dismisses immediately on the commit
- Another application takes the keyboard from it without becoming the active application, as Siri does. (Note: Switching applications alone doesn't dismiss Launcher: when a forwarded Cmd-Q quits the menu bar owner, macOS activates another application and the Launcher stays.)
- A window is placed into a zone (so the user can interact with it)
- An unmanaged window appears beneath the Launcher (see "Covered unmanaged windows"). Windows already beneath the Launcher when it opened or moved are tolerated (the user may have opened the Launcher over them deliberately).
- A zone is removed (see "Zone removal behavior")
- Zonogy opens its own Preferences window or About panel, or the user chooses "Check for Updates..." (so the Launcher does not cover the window that opens)

## Positioning

The launcher window should appear:

1. **Centered on the currently targeted zone** - The launcher is positioned at the center of the currently targeted zone's frame. If the zone is too small, the launcher window should extend beyond the zone, while keeping a gap from the display's side and bottom edges so it doesn't cover the add-zone or floating-zone indicators there. The launcher is not user-moveable; it re-centers when the **targeted zone changes** or **the targeted zone's frame changes** (e.g., zone add/remove/resize).
2. If the targeted zone is the floating zone (which has no visible placeholder), center on the display containing the floating zone

## User Interface

### Visual Design

The launcher window should be a floating panel that stays above all other windows. It should have an elegant, professional appearance matching macOS design language:

- **Background:** Vibrancy/blur effect (NSVisualEffectView) for a modern translucent look
- **Shape:** Rounded rectangle with appropriate corner radius
- **Edge:** A faint glass rim, brightest along the top
- **Size:** Approximately 500-600px wide, height adjusts based on content (max ~400px with scrolling)
- **Scroll bar:** A slim bar that floats over the rows and hides when idle, whatever the system's "Show scroll bars" setting, so the rows keep their full width
- **No title bar** - borderless window style

### Layout

1. **Search field** at the top - focused immediately when launcher opens
2. **Results list** below showing filtered items
3. Each non-window item row displays:
   - Icon (application icon or file icon)
   - Display name
   - Running indicator (small dot) for running applications
   - Window-in-zone indicator (small window glyph after the name) for running applications whose preferred window is currently placed in a tiling or floating zone. The preferred window is the one that selecting the app would activate (see Window Placement → "If selecting a running app with 1+ managed windows").
   - Window count (small number next to the expandable indicator) for running applications with one or more managed windows
   - Expandable indicator (">") for running applications
4. A window item row in the main list (see **Windows**) displays the application icon, the window title, the window-in-zone indicator if the window is placed in a zone, and the application name at the right edge

### Empty State

When no items match the query, display a friendly empty state message rather than a blank list.

## Item Types and Sources

An item is anything the Launcher lists. A window item is a window; a non-window item is an application, a file, or a directory.

### Applications

All applications known to the OS are included, except ignored ones (see `ignoredBundleIdentifiers` in the main spec's Configuration section):

- **Discovery modes:** Directory scanning of standard application locations (default) or Spotlight database (configurable)
- **Explicit apps:** Apps in non-standard locations (e.g., Finder.app in `/System/Library/CoreServices/`) are included via an explicit list in the code
- **Display name:** Uses `FileManager.displayName(atPath:)` which returns the same name shown in Finder/Dock. We strip any ".app" at the end.

### Windows

Windows are found in two ways:

- **Search:** Typing in the main list also finds the windows of every application by title (see **Search and Filtering**). A window whose title is just its application's name is left out (its row would only repeat the application's).
- **Drill-down:** When a running application is selected, the user can drill down to that application's window list (even when Zonogy currently tracks zero managed windows).

In both:

- Uses Zonogy's tracked windows as the source of truth (rather than direct Accessibility API enumeration)
- Only shows windows that Zonogy has captured (i.e., zone-manageable standard windows)
- Displays window title from accessibility API (titles change frequently so cannot be cached)
- **Title cleanup:** Strips redundant app name suffixes (e.g., " - Safari", " — Xcode") since the app is already shown in the row or the header
- Shows a window icon glyph for windows placed in a zone; windows not in any zone have no icon. Glyphs stay current while the list is open.

**Window Ordering:**

An application's drill-down window list shows windows not placed in any zone first, then windows in zones. The rationale is that zoned windows are already visible and tiled, so users are more likely to want to select a window that is not currently in a zone.

Within each group, windows are ordered by recency (most recently active first). Zonogy tracks when each managed window becomes active. Windows without recency data fall back to Zonogy ID order (discovery order), which typically places the main window first.

### Files and Directories

Users can extend the searchable list via configuration:

- Configuration file: `~/Library/Application Support/Zonogy/launcher-config.json`
- Each entry specifies a path and optional alias text
- Search matches against both filename and alias

## Search and Filtering

### Fuzzy Matching

Search uses subsequence matching. Query words, set apart by spaces, are matched separately, in any order: "zonogy main" matches "main.swift — Zonogy". Matching ignores case and accents. A query word matches an item name when:

1. **Order:** Its characters appear in the name in order, but not necessarily consecutively. Example: "ff" matches "Firefox".
2. **Skips:** After skipped characters, the next query character is in the same word or begins another word. Example: "vsc" matches "Visual Studio Code", but "dict" does not match "Digital Color Meter".
3. **Start:** The query word starts at the beginning of a word, unless its first two characters are side by side in the name. Example: "cal" matches "Fantastical", but "c" does not.

Rules 2 and 3 keep scattered characters from matching long names. A capital after a lowercase letter, like the "G" in "ChatGPT", and a number inside a word also begin a word.

Each row underlines the characters of its name or window title that the query matched.

### Ranking

When the query is non-empty, the matching items are sorted by:

1. **Per-query count** (descending): How many of the last 5 selections for this exact query count for this item. If count ≥ 3 (majority), the item is guaranteed to rank first regardless of other factors. What counts:
   - **For a non-window item:** selections of that item.
   - **For a window item:** selections of that particular window. A window is known by its Zonogy window id, not by its title (which changes), and only until the window closes or Zonogy quits. After that, the selection could have been any window of the same application, so it counts for every window item of that application that matches the query (see **Fuzzy Matching**). Once one of them is selected for the query again, the earlier selection counts for that window only.
2. **Combined score** (descending): Weighted blend of match quality (70%) and recency (30%):
   - **Match quality** (0.0–1.0): Scored based on how well the query matches the item's name or alias (for a window item, the window's title):
     - **Exact alias match:** Query exactly matches an item's configured alias (case-insensitive) → 1.0
     - **Word boundary bonus:** Matches at start of string or after whitespace score highest
     - **Delimiter bonus:** Matches after other characters that are not letters or digits, such as `-`, `_`, `.`, `/`, score well
     - **CamelCase bonus:** Matches at uppercase letters following lowercase
     - **Consecutive bonus:** Consecutive matched characters score higher than scattered matches
     - **Gap penalty:** Gaps between matched characters reduce score
     - **Best placement:** Each query word is scored at the place in the name where it fits best, even if its letters also appear earlier
   - **Recency score** (0.0–1.0): `1 / (1 + 0.03 × rank)` where rank is position in Zonogy's app recency list. Apps never used are treated as rank 50. A window item scores 0.
   - **Formula:** `0.7 × matchQuality + 0.3 × recencyScore`
3. **Tiebreaker**: non-window items alphabetically (case-insensitive name), then window items as in **Window Ordering**.

Non-window items thus generally come before window items: with no recency score, a window item comes first only when its title matches the query clearly better than their names do. So to reach a window, type something that does not also match an application well, or pick the window item: once the window has been picked for a query more often than a non-window item, the window comes first of the two.

Example: with an application named "Zonogy" and an editor window titled "main.swift — Zonogy", typing "zonogy" lists the application first. After the window is picked for "zonogy", it is listed first, also once its title changes to "notes.md — Zonogy". The editor's other windows are unaffected, even ones that match "zonogy". After Zonogy restarts, every editor window that matches "zonogy" comes before the application, until one of them is picked again.

When the query is empty, the list shows no window items, and ranking uses recency then alphabetical.

### History Persistence

Persisted to `~/Library/Application Support/Zonogy/launcher-history.json`:

- **Per-query history:** Last 5 selections for each query (recorded on activation or drill-down). For a selected window item, only its application is recorded, as a selection of one of that application's windows; which window it was (i.e., its Zonogy window id) is not persisted.
- **Application recency:** Apps ordered by last activation (updated by Zonogy's window management)

## Navigation and Interaction

### Keyboard Navigation

- **Up/Down arrows:** Select item from the filtered list
- **Enter:** Activate selected item (launch app, focus window, open file)
- **Option-Enter (app row):** Opens a new window of the selected application in the targeted zone (see "Option mode" below).
- **Tab:** When a running app is selected, drill into window list
- **Right arrow:** When cursor is at end of search string, same as Tab (drill into window list)
- **Left arrow (in window list):** When cursor is at start of search string, same as Shift-Tab (return to app list)
- **Shift-Tab or Escape (in window list):** Return to main app list
- **Escape (in main list):** Dismiss launcher without action
- **Cmd-M / Cmd-W:** Remove the targeted zone (if more than one tiling zone on the display); simply hides Launcher if last tiling zone on display

### Option Mode

While the Launcher is open in app-list mode and Option is held, each application row replaces its `[window count] >` chevron with a non-interactive "+" badge. Releasing Option restores the chevron. Selecting an application row (Enter or click) while Option is held opens a new window of that app in the targeted zone instead of performing the default action (for running apps Zonogy activates the app and simulates a Cmd-N keystroke; for non-running apps Zonogy launches the app). Option mode only affects application rows; other rows are unchanged. No effect in the window list mode.

### Mouse Interaction

- **Hover:** Selects item (same visual as keyboard selection)
- **Click:** Activates item immediately (launch app, focus window)
- **Drag app row:** Starts the same zone-targeting drag as dragging that app from DockMenus. If the app has a preferred managed window, that window is what gets dragged. Otherwise dropping onto a tiling zone, floating indicator, floating window, or add-zone indicator retargets there and launches/activates the app.
- **Option-drag app row (new window):** Same dynamic Option behavior as Dock-icon drags (see [SPECIFICATION-DOCKMENUS.md](SPECIFICATION-DOCKMENUS.md)). While the user drags an app row, holding Option toggles the drag preview to show a "+" affordance and the app name; releasing Option restores the default preview. Whether the drop creates a new window or completes the default action is decided by Option state at the moment the mouse is released.
- **Drag window row:** Starts the same drag-and-drop behavior as dragging that window row from DockMenus.
- **Drag file/folder row:** Starts a launchable-item drag that opens the dropped item like Zonogy's external file/URL drops. Empty tiling zones, the floating indicator and floating window, and the add-zone indicator are valid without modifiers; occupied tiling zones only become valid drop targets while Control-Command is held.
- **Escape during a drag:** Cancels any in-flight row drag.
- **Window-list `Menu Bar` row:** Click-only; never draggable.
- **Drill-down chevron:** Hover brightens icon; click shows press animation before drilling into window list. Dragging begins only from the row surface outside the chevron.
- **Back chevron:** Replaces the search field's magnifying glass in window list mode. Same hover and press feedback as the drill-down chevron; click returns to the main app list.

### Shortcut Forwarding

Certain keyboard shortcuts are forwarded to the menu bar owner app (the frontmost non-Zonogy application) so users can issue common commands while the Launcher is visible: Cmd-N (new window), Cmd-Shift-N (new private window), Cmd-O (open), and Cmd-Q (quit).

### Window List Mode

When drilling into an application's windows:

1. The list is replaced with that application's managed windows (which may be empty)
2. Search field is cleared
3. If at least one window exists, the first actual window is selected (not the app header); otherwise the app header (Menu Bar entry) is selected
4. Same fuzzy matching applies to window titles; when searching, windows are ranked by match quality with recency order as the tie-breaker

**App Header Entry:**

- First entry in window list shows app icon and name
- Distinct visual styling from window entries
- Activating it focuses the app without targeting a specific window
- Always visible regardless of search filter

### After Selection

After selecting any item via Enter:

- Query is cleared
- If in window mode, returns to main app list
- Launcher window closes

## Integration with Zonogy Window Management

### Window Placement

When the user selects a window or launches an application:

1. **If selecting an existing window:**
   - If minimized: resize/position to the eventual placement frame before unminimizing for smooth animation (see "Accessibility API Workarounds" in SPECIFICATION.md). Then place using standard Zonogy placement rules.
   - If not minimized: move the window using standard Zonogy placement rules (if not already there)
   - Uses the targeted zone for placement

2. **If selecting a running app with 1+ managed windows:**
   - Selects the preferred window and treats as window selection (zone placement as above)
   - **Main window apps** (`hasMainWindow: true` in config): selects the main window (lowest `CGWindowID`), unless it is already placed in a zone; then selects as for other apps
   - **Other apps** (default): selects the same window as drilling down and opening the first window row (not-in-zone first, then recency)
   - Pre-configured main window apps: Mail, Notes, Messages, Calendar, Reminders, Music, Photos

3. **If launching a new application:**
   - The new window will be placed into the targeted zone via normal Zonogy window capture
   - If the first windows Zonogy finds from the application are all minimized (it restores windows that were minimized when it last quit), Zonogy then selects the application as in 2, so the launch doesn't end with no window.

4. **If activating an app header (not a specific window):**
   - Use `app.activate(options: [.activateIgnoringOtherApps])` without changing window placement

**Note:** When Launcher moves a window out of its source zone, that zone becoming empty does not trigger the normal "target the emptied zone" or auto-show behaviors—the user's intended target is preserved.

## Configuration

### Settings Integration

Launcher settings should integrate with Zonogy's existing configuration system:

- **Activation shortcut:** Control-Command-Space (default), configurable
- **Targeting preference:** `Launcher keyboard shortcut targets zone with active window` in Preferences → Zones → Replacing focused window (default off)
- **App discovery mode:** Directory scanning or Spotlight

### Configuration Files

- **History:** `~/Library/Application Support/Zonogy/launcher-history.json`
- **Custom items:** `~/Library/Application Support/Zonogy/launcher-config.json`

Custom items config schema:

```json
{
  "items": [
    {
      "path": "/path/to/file/or/directory",
      "alias": "optional alias text"
    },
    {
      "bundleIdentifier": "com.example.app",
      "alias": "optional alias for existing app"
    }
  ]
}
```

## Implementation Notes

### Accessibility API Workarounds

- **Auto-show grace period:** When a window is minimized or closed in a tiling zone, the Launcher auto-shows. However, macOS may automatically focus another window, which would normally trigger the Launcher to dismiss. To prevent this, the Launcher ignores focus shifting to another window for 0.5 seconds after auto-showing.

### Application Quits

The Launcher watches `NSWorkspace.runningApplications`, as Zonogy does to notice application quits (see **Additional Notes** in [SPECIFICATION-IMPLEMENTATION.md](SPECIFICATION-IMPLEMENTATION.md)), to (1) take the keyboard back after the frontmost application quits (causing another to become key), and (2) keep its running indicators current.

### Window Configuration

The launcher window should be configured as:

- `styleMask: [.borderless]`
- `level: .popUpMenu`, above zone overlays and the Dock
- `backgroundColor: .clear`
- Non-activating where possible to avoid interfering with window focus until selection

### Performance

- **Application caching:** The app list is pre-loaded at Zonogy startup and cached in memory. Launcher opens display the cached list instantly.
- **Lazy icon loading:** Icons are loaded on-demand as rows appear, avoiding upfront I/O overhead.
- **Automatic refresh:** Zonogy watches standard application roots (`/Applications`, `/System/Applications`, `/System/Library/CoreServices/Applications`, `~/Applications`) and debounces filesystem events before reloading the non-window items; if Launcher is open in app-list mode, its list updates in place.
- **Manual refresh fallback:** Opening Preferences forces an immediate rescan of the non-window items, reloads `launcher-config.json` (for alias changes), and reloads all `config.json` fields (exceptions, ignored bundle identifiers, `deriveBundleIdFromPathForProcesses`), using the same in-place update behavior for the launcher list.
- Search filtering should be responsive (< 16ms for 60fps feel)
- Window enumeration on tab-into-app should be fast (uses Zonogy's tracked windows)
