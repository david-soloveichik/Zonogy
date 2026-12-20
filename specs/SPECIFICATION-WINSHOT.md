# WinShot Snapshots

WinShot allows users to save and restore window arrangement snapshots. Unlike virtual desktops, the same window can appear in multiple snapshots.

## Creating Snapshots

- Explicitly created with the Control-Cmd-/ (default) shortcut on the active display.
- Automatically created according to the auto-save mode set in Preferences (see **Automatic Snapshots** below).
- Each snapshot stores: zone configuration (count and frames), windows in zones (including floating zone), active window info, Sticky Resize remembered sizes (if any), and a low-resolution thumbnail.
  - The thumbnail is an abstract composite — each window in the snapshot is captured individually and drawn at its zone position on a plain background, with no desktop, other windows, or Zonogy interface shown.
  - We want the thumbnail to show the windows as they looked when the arrangement was last on screen. To achieve this as best as we can: we capture window images when the snapshot is taken and again when the arrangement leaves the screen. The earlier image is taken so that if a window is already resized by the time we take the next image (by more than about 10%), then we keep its earlier image.
- Snapshots belong to the display they were captured on (the chooser shows one display's snapshots), but an arrangement can be opened on another display by dragging its thumbnail there (see **Chooser Window**). While a display is disconnected, its snapshots are kept on a neighboring display (see **Disconnected Displays**).
- Max snapshots per display is configured in Preferences; oldest removed when limit exceeded ("oldest" meaning least recently on screen, here and below).
- A snapshot is removed when any window in it is closed.
- If creating a snapshot with the same zone occupancy signature as an existing one, the old snapshot is replaced. The signature includes each window's zone assignment, the floating-zone occupant, and which tiling zones are present even when empty.

## Automatic Snapshots

The "Auto-save" setting in Preferences offers three choices, each a superset of the one before it:

- **never**: snapshots are created only with the Control-Cmd-/ shortcut (default).
- **before Clear/Reset or restore**: Automatically captured before Clear/Reset Zones (default Control-Cmd-Escape). Switching to a different snapshot from the chooser likewise saves a snapshot first, as does disconnecting a display (which minimizes its windows).
- **after every change**: everything the previous choice does, plus continuous background capture as described below.

### Auto-save after every change

With "after every change" chosen, each display's arrangement is saved automatically once it has stayed put for the settle delay (see **Settle Delay** in [SPECIFICATION.md](SPECIFICATION.md)). Any change to the arrangement counts: which window occupies which zone (including moves and swaps between zones), which tiling zones are present (so adding or removing a zone counts, even an empty one), the size or position of a zone or of the floating window, and, with Sticky Resize on, the size of a tiled window. Changing only which window is active does not count. As with manual saves, an automatic capture replaces the snapshot with the same occupancy signature, so a change that only moves or resizes something updates that arrangement's snapshot rather than adding another.

Tracking is per display, and the settle delay restarts on each change so only the arrangement that ultimately settles is captured. Displays in a full-screen Space are not tracked. A display entering native full screen captures its arrangement first, so the arrangement from before full screen is saved.

Opening the chooser captures the current arrangement immediately, and a snapshot that settles while the chooser is open is saved without disturbing it.

## Disconnected Displays

When a display is disconnected, its snapshots move to the neighboring display: the remaining display it touched along the longest edge. If both displays have a snapshot of the same arrangement (it was opened on the other display, say), only the newer one is kept. The merged list is subject to the neighbor's snapshot limit, so the oldest snapshots of either display may be dropped. When the display is reconnected, its surviving snapshots return to it.

## Chooser Window

- The "Show WinShot Switcher" shortcut (default Control-Cmd-Tab) shows a floating horizontal strip chooser (like Command-Tab) on the active display.
- Hold the shortcut's modifiers and repeatedly press its key to cycle forward through snapshots; add Shift to cycle in reverse. (If the configured shortcut already includes Shift, reverse cycling is unavailable.)
- Escape key or click outside to cancel.
- Release the shortcut's modifiers to restore the selected snapshot. Alternatively, click on a snapshot to immediately restore it.
- Drag a thumbnail to a display and release to open that arrangement there, fitted to that display (see **Snapshot Restoration**). The thumbnail follows the cursor and the display under it is highlighted. The snapshot stays with the display it was captured on.
- Red "x" button on each snapshot allows deletion (appears on hover).
- On a display paused for a native full-screen window (see **Full-screen pause** in [SPECIFICATION.md](SPECIFICATION.md)), the chooser still opens. It pre-selects the most recent saved arrangement (the idea is that releasing the shortcut returns to the arrangement from just before full screen). Choosing an arrangement takes the window out of full-screen mode, and opens the arrangement; the former full-screen window is placed if the arrangement includes it, minimized otherwise. On a display paused for non-native full screen there is nothing to leave, so the chooser does not open.
- Thumbnails sit in a single horizontal row, most recent on the left. Each thumbnail is placed by when its arrangement was last on screen (not when it was first set up). The currently live arrangement counts as on screen up to the present. The gap between two consecutive thumbnails encodes the time elapsed between those last-on-screen moments. Spacing is relative to the whole set: intervals are scaled logarithmically — shortest tight, longest wide — so differences stay visible whether the set spans seconds or days. (Roughly even spacing stays uniformly tight; gaps open only where intervals genuinely differ.)
- Under each thumbnail, two centered rows of application icons describe the snapshot: the top row shows one icon per occupied tiling zone, ordered by zone index, and the bottom row shows the floating-zone window's icon, if any.
- The chooser window fits the gap-spaced thumbnails up to a fraction of the display width, so wider displays show more at once; when the strip is wider than that, the chooser scrolls to keep the selected thumbnail visible.

## Snapshot Restoration

- With auto-save snapshots enabled, switching to a prior snapshot first saves the current arrangement of the display it opens on. (This should be logically equivalent to first Clear/Reset Zones, and then restore.)
- Restores the saved zone count and frames, fitted to the display's current visible bounds, so the zone proportions carry over when an arrangement opens on another display (or the visible bounds changed since the capture). The floating window keeps its size, centered at the same relative position and nudged to stay within the visible bounds (shrunk only if it is larger than them).
- Unminimizes all windows (tiled and floating) in parallel first, so users see new windows appear immediately.
- Activates the previously active window. But if the restore includes a floating window and the "Keep floating zone windows always on top" option is off, it activates the floating window instead, so that no tiled window covers it (see **Floating zone windows always on top** in [SPECIFICATION.md](SPECIFICATION.md)). (If no active window was recorded, or the restore does not include it, the floating window is activated instead, or else the most recently used of the restored windows.)
- Current windows not in the snapshot are minimized right after that activation. Subtle reason for this order: an application that is frontmost when its focused window is minimized brings its next window forward, even one on another display, where it can cover that display's floating window.
- Restore treats these programmatic minimizations as best-effort requests that must be verified: after each minimize, perform a short delayed AX minimized-state check (with a retry if needed) before finalizing restore cleanup for that window.
- Windows are pre-positioned (resized and moved) before unminimizing for smooth animation (see [SPECIFICATION-IMPLEMENTATION.md](SPECIFICATION-IMPLEMENTATION.md)).
- Restores any saved Sticky Resize remembered sizes for the snapshot's windows (scaled along with their zones), so manually resized windows return to their custom sizes when reactivated.
- **Targeting after restore:**
  - If the current target is on the restored display, apply standard targeting rules (prefer lowest-index empty tiling zone, or floating zone if all tiling zones are filled).
  - If the current target is on another display, leave targeting unchanged.

For floating zone protection and notification suppression details, see [SPECIFICATION-IMPLEMENTATION.md](SPECIFICATION-IMPLEMENTATION.md).
