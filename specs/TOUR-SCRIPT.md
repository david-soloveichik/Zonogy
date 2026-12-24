# Tour script

Every word the tour shows, chapter by chapter, in the order it appears. The app does not read this file: the
words live in `Sources/Tour/` and in the scene generators run by `scripts/build-tour-animations.sh`, and this
script is kept in sync with them. To change the wording, edit it here and have the edit (see `git diff`)
carried into the sources; pages and captions are then re-checked to still fit.

The tour's web page, `docs/tour.md` (linked from the README), is built from this file by
`scripts/build-web-tour.py`, with each token's default keys. Run it after changing this file;
`scripts/build-tour-animations.sh` also runs it after regenerating the scenes.

## How to edit

- Change wording freely. You can also delete, add, split, merge, or reorder paragraphs, bullets, and pages.
- Keep each block's marker, so the edit can be traced back to the sources:
  - `## Chapter: Welcome` starts a chapter. Its name appears in the strip along the top of the window.
  - `### 2. Zones` is a page; the text after the number is the page's title.
  - A plain paragraph is a paragraph of body text.
  - Italic lines on Setup mark when the text below them appears. The tour omits the italic lines themselves.
  - `- **Lead** text` is a bullet. The bold part is set in bold in the app.
  - `> Try it: ...` is the tinted "Try it" line. The words "Try it:" are added by the app.
  - `> **Lead** text` is a note, set off in an orange box.
  - `[Button: ...]`, `[Checkbox: ...]` and `[Banners: ...]` are controls. Only a button's or checkbox's title can be edited here.
  - Lines under `Scene captions` are text drawn inside the animation above the page: `Caption:` lines appear one after another under the picture, `Label:` lines point at parts of it, and `Keycap:` lines are the keycaps drawn under the display for keys the user can change (keys that cannot change, such as the arrows, are not listed). Each is a token: the cap shows the current keys, or the token's words while that shortcut is unset.
- Keep the `{tokens}`. The app replaces each with the user's current binding. Keys the text names directly are in backticks, such as `⌘W`. The app sets both in the accent color, so they stand out.

| Token | Stands for | Default |
|---|---|---|
| `{minimize}` | Minimize Focused Window | ⌘M |
| `{add zone}` | Add Zone | ⌃⌘= |
| `{one zone}` | Collapse to One Zone | ⌃⌘0 |
| `{clear}` | Clear/Reset Zones (Active Display) | ⌃⌘⎋ |
| `{launcher}` | Show Launcher | ⌃⌘Space |
| `{cmdtab}` | CmdTab Window Switcher | ⌘⇥ |
| `{gesture keys}` | the Mouse Gestures modifiers | ⌃⌘ |
| `{gesture click}` | a click with the Mouse Gestures modifiers held | ⌃⌘-click |
| `{navigation keys}` | the Zone Navigation modifiers | ⌃⌘ |
| `{move key}` | the key of Move Focused Window to Destination | ↩ |
| `{launcher key}` | the key of Show Launcher | Space |
| `{add key}` | the key of Add Zone | = |
| `{remove key}` | the key of Remove Zone | - |
| `{minimize key}` | the key of Minimize Focused Window | M |
| `{save snapshot}` | Save WinShot Snapshot | ⌃⌘/ |
| `{chooser}` | Show WinShot Switcher | ⌃⌘⇥ |
| `{chooser hold}` | the modifiers of Show WinShot Switcher | ⌃⌘ |
| `{chooser tap}` | the key of Show WinShot Switcher | ⇥ |

## What limits the wording

- **Window height.** The tallest page sets the window height for the whole tour. With the default shortcuts, Choosing a destination zone and Shortcuts for the selected zone are the tallest pages at 583 points. Stepping between zones is two points shorter. A line of body text is about 16 points and holds about 88 characters. A scene takes 378 points on a one-display page, 407 on one with keycaps under the display, and 258 on a two-display page.
- **Captions** sit on one line under the picture. The longest is 72 characters. Much longer captions may not fit.
- **Labels** are placed by hand around the picture. Keep them about as short as they are.
- **Shared text.** Four things here are also used elsewhere, so changing them changes that place too unless you say otherwise:
  - The banners and the lines below them are also shown in Preferences > General.
  - "Enable WinShot" is also the checkbox title in Preferences > Snapshots.
  - The tour and Preferences > General share the Finish setting up sheet (see Other text).
  - The names of the Mouse, Keyboard and WinShot chapters also name the Preferences buttons that open them (see Other text).

---

## Chapter: Welcome

### 1. Setup

Zonogy needs permission to move and resize windows and respond to keyboard shortcuts.

[Banners: Accessibility]

*While permission is missing*

Once you grant permission, Zonogy restarts and returns to this page.

*Once permission is granted*

Review the recommended Desktop & Dock settings. For example, Zonogy extensively uses window minimization and the option to minimize windows into their app's Dock icon avoids filling up the Dock with extra icons.

[Button: Finish setting up…]

### 2. Zones

Scene captions (`zones`):
- Label: Launcher
- Caption: Minimizing a window leaves its zone empty
- Caption: Pick any window in the Launcher to fill the zone

Zonogy divides each display into zones that are either empty or hold one window. When you minimize or close a window, the Launcher opens in that empty zone.

> Try it: Drag this tour aside, then click the yellow minimize button on a tiled window. In the Launcher, click › next to the app's name and pick the window you minimized.

### 3. The destination zone

Scene captions (`destination`):
- Label: Reply
- Caption: The email reply opens in the destination zone
- Caption: The glow moves to the next empty zone
- Caption: When every zone is occupied, the new window opens in the floating zone

The destination zone is marked with a 'glow', indicating where the next opened window will be placed.

When every zone is occupied, the new window opens in the floating zone, above the tiles.

### 4. Changing the layout

Scene captions (`layout`):
- Label: New Zone Bar
- Label: Empty zone
- Caption: Click a New Zone Bar to add a zone
- Caption: Click × on an empty zone to remove it

Click a New Zone Bar at the side of the display to add a zone. (The bar isn't shown when that side is full.)

Click × on an empty zone to remove it.

### 5. Finding windows

Scene captions (`finding`):
- Caption: CmdTab switches between windows, most recent first
- Caption: Hover over a Dock icon to choose one of the app's windows

- **Launcher ({launcher}):** search for any app or window.
- **CmdTab ({cmdtab}):** switch between windows of all apps, most recent first.
- **Dock:** click for the main or last-used window. Hover to list all windows of an app.

Click Zonogy's menu bar icon and choose Help > Zonogy Tour… to reopen this tour.

If Zonogy ignores a window by mistake or tiles one it shouldn't, choose Inspect Frontmost Window… from the Zonogy menu.

---

## Chapter: Mouse

### 1. Moving and resizing

Scene captions (`moving`):
- Caption: Drag one window onto another to swap them
- Caption: Drag the bar between zones to resize them
- Caption: A window too wide for its zone slides into view when you click it

Drag a tiled window to another zone. If that zone is occupied, the windows swap places.

Drag a floating zone window onto a New Zone Bar to place it in a new tiling zone.

To resize two zones, hover between them and drag the bar that appears. If you resize a window by its edge, it snaps back when you switch windows.

### 2. Dragging from the Dock

Scene captions (`dock-drag`):
- Caption: Drag a Dock icon to open the app's main or last-used window
- Caption: Hover over a Dock icon to see the window list
- Caption: Drag the window you want from the list onto a zone

Drag an app's Dock icon onto a zone to open its main or last-used window there.

To choose a specific window, hover over the Dock icon and drag the window's name from the menu.

Hold `Shift` for the usual Dock actions (e.g., to rearrange Dock icons).

### 3. More ways to drag from the Dock

Scene captions (`dock-drag-more`):
- Label: New Zone Bar
- Label: Floating zone window
- Caption: Drop a Dock icon or window on a New Zone Bar
- Caption: Or on a floating zone window to replace it at the same size and position

Drop a Dock icon or window on a New Zone Bar to open it in a new zone.

Or on a floating zone window to replace it at the same size and position.

Hold `Option` while dragging to open a new window of the app instead.

### 4. Choosing a destination zone

Scene captions (`replace`):
- Keycap: {gesture click}
- Caption: Hold the modifier keys and click a zone to make it the destination
- Caption: The reply opens there, and Zonogy minimizes the previous window
- Caption: A reply can also take the place of the main Mail window

Zonogy uses Control-Command (`⌃⌘`) for many shortcuts and mouse gestures (configurable).

Hold {gesture keys} and click any zone to make it the destination. If the zone already has a window, Zonogy minimizes it when the next one opens there.

Drop a file on an empty zone or a New Zone Bar to open it there.

Click the Floating Zone Bar at the bottom of the display to make the next window float above the tiles. You can also drop windows and other items on the bar.

### 5. Dragging with modifier keys

Scene captions (`modifier-drag`):
- Keycap: {gesture keys}
- Caption: Hold the modifier keys and drag from anywhere in the window
- Caption: Release the keys, then tap them to make the window float
- Caption: Repeat with a floating zone window to drop it onto an occupied zone

Hold {gesture keys} and drag anywhere inside a window to move it.

While still dragging, release and tap {gesture keys} again to switch between tiling and floating.

> Try it: Hold {gesture keys} and drag a window by its center. Keep dragging as you release {gesture keys} and then tap {gesture keys}.

---

## Chapter: Keyboard

### 1. Adding and removing zones

Scene captions (`keyboard-zones`):
- Keycap: {add zone}
- Keycap: {minimize}
- Caption: The Launcher opens in the new zone
- Caption: Minimize a window and the Launcher reopens in its zone
- Caption: Press the minimize shortcut again to remove the zone

You can use Zonogy without keyboard shortcuts, but they can make you more efficient.

Press {add zone} to add a zone. The Launcher opens in the new zone.

Press {minimize} to minimize the focused window or `⌘W` to close it. The Launcher opens in the empty zone. Press the same shortcut again to remove the zone.

### 2. One zone

Scene captions (`keyboard-one-zone`):
- Keycap: {one zone}
- Caption: Keep only the focused window's zone
- Caption: The window fills the display, and Zonogy minimizes the others

Press {one zone} to keep only the focused window's zone, or hold {gesture keys} and double-click a window. That window fills the display, and Zonogy minimizes the others.

### 3. Clearing the display

Scene captions (`keyboard-clear`):
- Keycap: {clear}
- Caption: Clear the display to minimize all windows and keep the zones
- Caption: Press the shortcut again to go back to one zone

Press {clear} to minimize all windows on the display. The zones stay in place. Press the shortcut again to go back to one zone.

### 4. Stepping between zones

Scene captions (`keyboard-stepping`):
- Keycap: {navigation keys}
- Caption: Hold the modifier keys and use the arrows to move the circle
- Caption: Release the keys to open the Launcher in the empty zone
- Caption: Release the keys to focus the selected window

Hold {navigation keys} and use the arrow keys to move the circle from zone to zone.

Jump keys take you straight to a zone or display. See Preferences > Shortcuts.

Release {navigation keys} to focus the window in the selected zone. If the zone is empty, it becomes the destination.

> Try it: Hold {navigation keys}, press a few arrow keys, then release {navigation keys}.

### 5. Shortcuts for the selected zone

Scene captions (`keyboard-acting`):
- Keycap: {navigation keys}
- Keycap: {move key}
- Keycap: {add key}
- Caption: Move the focused window to the zone marked by the circle
- Caption: The Launcher opens in the new zone below

Keep holding {navigation keys} to use these shortcuts in the selected zone. Press `esc` to cancel.

- **{move key}** moves the focused window into this zone.
- **{launcher key}** makes this zone the destination and opens the Launcher.
- **{add key}** adds a zone, minus ({remove key}) removes this zone, and {minimize key} minimizes its window.

> Try it: Click a tiled window. Hold {navigation keys}, use the arrows to select another zone, then press {move key}.

---

## Chapter: WinShot

### 1. WinShot snapshots

Scene captions (`winshot-switching`):
- Caption: The chooser shows saved arrangements, most recent first
- Caption: Restoring one brings back its zones and its windows
- Caption: A window can be part of several arrangements

A snapshot lets you restore a display's zones and the windows in them.

Closing a window removes every snapshot that includes it.

[Checkbox: Enable WinShot]

Screen Recording is optional. WinShot uses it only for snapshot thumbnails.

[Banners: Screen Recording]

### 2. Saving and restoring snapshots

Scene captions (`winshot-display`):
- Caption: Drag a snapshot to another display to restore it there

Press {save snapshot} to save the arrangement on the active display, or choose Save Snapshot from the Zonogy menu. You can set up automatic saves in Preferences > Snapshots.

Hold {chooser hold} and tap {chooser tap} to see the snapshots, most recent first. Tap again to step through them. Release the keys to restore the selected snapshot.

- **Click a thumbnail** to restore the snapshot. Click × to delete it.
- **Drag a thumbnail to another display** to restore the snapshot there.

> Try it: With WinShot on, press {save snapshot}. Swap two tiled windows on the same display and press {save snapshot} again. Press {chooser} to switch back.

---

## Other text

### The tour window

- Window title: Zonogy Tour
- The strip along the top lists all chapters. A rounded highlight surrounds the current chapter's name and page dots. Hover over a dot to see the page title.
- Back and Continue turn the pages, as do ← and →. On the first page of a chapter, Back opens the previous chapter's last page.
- On the last page of each chapter, the forward button reads Continue to Mouse →, Continue to Keyboard →, Continue to WinShot → or Done, in that order.

### Finish setting up

Finish setting up… on Setup and Details… on the Desktop & Dock banner in Preferences > General open the same sheet. A green check mark shows which settings match the recommendations and a red cross marks the others. The marks follow System Settings as it changes.

Check these options in System Settings > Desktop & Dock.

✓ Set, ✗ Not set

- **Minimize windows using:** Scale Effect. It minimizes windows faster.
- **Minimize windows into application icon:** on, so minimized windows don't fill the Dock.
- **Drag windows to left or right edge of screen to tile:** off. It interferes with dropping windows on a New Zone Bar.
- **Displays have separate Spaces:** on (the macOS default).
- **Stage Manager:** off. Zonogy takes its place.

[Button: Open Desktop & Dock Settings…]

The README has more suggestions, including how to remap Caps Lock.

[Button: Open Additional Suggestions…]
[Button: Done]

### Where the tour is opened from

- Welcome opens on first launch. If a permission is missing when you open Setup or WinShot snapshots, a restart while you're on that page brings you back to it. This lets you continue the tour after granting Accessibility or Screen Recording.
- Help menu: Zonogy Tour... (reopens the tour at the page last shown)
- Preferences > Shortcuts, buttons: Mouse Tour… and Keyboard Tour… (open the Mouse and Keyboard chapters)
- Preferences > Snapshots, button: WinShot Tour… (opens the WinShot chapter)

### Permission banners (shared with Preferences > General)

Welcome shows the Accessibility banner, WinShot shows the Screen Recording banner and Preferences > General shows both.

- Accessibility, granted: Accessibility permission granted
- Accessibility, missing: Accessibility permission required
- Screen Recording, granted: Screen Recording permission granted (for WinShot Snapshots)
- Screen Recording, missing: Screen Recording permission not granted (for WinShot Snapshots)
- Button on each: Open Settings…
- Line below the banners, on macOS 27.3 and later while Accessibility is missing: When System Settings asks, click Override System Protections. Zonogy arranges the windows of all your apps, so Choose Apps is not enough.
- Small gray line in Setup and Preferences > General when a listed permission is missing: Already on in System Settings? Remove Zonogy with − and add it again.
- On macOS 27.3 and later, the Accessibility banner says System & App Protection Override in place of Accessibility, the name System Settings gives it there.

### Scene descriptions (read by VoiceOver, never shown)

- `zones`: Zones in Zonogy. Two windows sit side by side. When you minimize the window on the right, the Launcher opens in the empty zone. The window you choose fills that zone. The window on the left stays put.
- `destination`: The destination zone in Zonogy. An email reply opens in the zone marked by a glow. The glow moves to another empty zone, where the next reply opens. Once all the zones are occupied, a third reply opens in the floating zone, above the tiles.
- `layout`: Changing the layout in Zonogy. Click a New Zone Bar on either side of the display to add a zone on that side. The Launcher opens in the empty zone. Click the zone's close button to remove it.
- `finding`: Finding windows in Zonogy. CmdTab lists windows, most recent first. The window you choose fills the empty destination zone. You can also hover over a Dock icon and choose one of the app's windows.
- `moving`: Moving and resizing in Zonogy. Drag one tiled window onto another to swap them. Drag the bar between zones to resize them. A window too wide for its zone extends past the edge of the display. It slides into view when you click it.
- `dock-drag`: Dragging from the Dock in Zonogy. Drag an app's Dock icon onto a zone to open its main or last-used window there. To choose a specific window, hover over the Dock icon and drag the window's name from the list. If the zone is occupied, Zonogy minimizes the previous window.
- `dock-drag-more`: More ways to drag from the Dock in Zonogy. Drop a Dock icon on a New Zone Bar to open the app's window in a new zone below the existing one. Drop one on a floating zone window to replace it at the same size and position. Zonogy minimizes the previous window.
- `replace`: Choosing a destination zone in Zonogy. All the zones are occupied. Hold the modifier keys and click a window to make its zone the destination. An email reply opens there and Zonogy minimizes the previous window. If you choose Mail's own zone, the next reply replaces the main Mail window.
- `modifier-drag`: Dragging with modifier keys in Zonogy. Hold the modifier keys and drag a tiled window from the middle. Keep dragging as you release the keys and tap them again. The window floats, leaving its zone empty. Repeat with the floating zone window to drop it onto an occupied zone. Zonogy minimizes the window it replaces.
- `keyboard-zones`: Adding and removing zones with the keyboard in Zonogy. The Launcher opens in a new zone. Choose a window, then minimize it. The Launcher reopens in the same zone. Press the minimize shortcut again to remove the zone.
- `keyboard-one-zone`: Keeping one zone in Zonogy. The focused window fills the display. Zonogy minimizes the other windows and removes their zones.
- `keyboard-clear`: Clearing a display in Zonogy. The first press minimizes every window on the display and leaves the zones in place. The Launcher opens in one of the empty zones. A second press resets the display to one zone.
- `keyboard-stepping`: Stepping between zones in Zonogy. Hold the modifier keys and use the arrows to move a circle between zones. Release the keys to focus the window in the selected zone. If the zone is empty, it becomes the destination and the Launcher opens there.
- `keyboard-acting`: Shortcuts for the selected zone in Zonogy. A circle marks the selected zone. Keep holding the modifier keys and press the move key to swap the focused window with the window in that zone. The add key creates a zone below the selected one and opens the Launcher there.
- `winshot-switching`: WinShot snapshots in Zonogy. The chooser shows a timeline of saved window arrangements, most recent first. Restoring one brings back its zones and its windows. The same window can be part of several arrangements.
- `winshot-display`: Restoring a WinShot snapshot on another display. Drag a thumbnail from the chooser to another display. Zonogy adjusts the layout to fit that display.
