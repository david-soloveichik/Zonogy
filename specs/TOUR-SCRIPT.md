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
  - `### 3. Zones` is a page; the text after the number is the page's title.
  - A plain paragraph is a paragraph of body text.
  - `- **Lead** text` is a bullet. The bold part is set in bold in the app.
  - `> Try it: ...` is the tinted "Try it" line. The words "Try it:" are added by the app.
  - `> **Lead** text` is a note, set off in an orange box.
  - `[Button: ...]`, `[Checkbox: ...]` and `[Banners: ...]` are controls. Only a button's or checkbox's title can be edited here.
  - `[Status: ...]` is a small capsule with an orange warning sign, shown only if what it says is so when the page opens.
  - `#### Zonogy menu` starts a part of the page that reads as a page of its own, under a line across the page. Its title is set like the page's.
  - `[Picture: ...]` followed by `→ **Lead** text` lines is a picture, drawn like the scenes, with the lines beside it. Each line sits level with the place in the picture it points at, with an arrow to it; the picture's script decides those places, in the lines' order. Right under a `####` title, the picture starts level with the title.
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
| `{chooser hold}` | the modifiers of Show WinShot Switcher | ⌃⌘ |
| `{chooser tap}` | the key of Show WinShot Switcher | ⇥ |

## What limits the wording

- **Window height.** The window is as tall as the tour's tallest page, in any chapter: now the Keyboard chapter's Acting on this zone, at 583 points. A page that grows past it makes the window taller for every page. Most pages have room for a few more lines; the Keyboard chapter's last two have almost none. A line of body text is about 16 points and holds about 88 characters. A scene takes 378 points on a one-display page, 407 on one with keycaps under the display, and 258 on a two-display page. Permissions is tallest with neither permission granted and all five recommended settings not set, at 487 points on macOS 27.3 and later. Beside the Zonogy menu picture on More to discover, each line sits level with its menu item, so the first should stay within about 5 lines.
- **Captions** sit on one line under the picture. The longest now is 70 characters; much longer will not fit.
- **Labels** are placed by hand around the picture. Keep them about as short as they are.
- **Shared text.** Four things here are also used elsewhere, so changing them changes that place too unless you say otherwise:
  - The banners and the lines below them are also shown in Preferences > General.
  - "Enable WinShot" is also the checkbox title in Preferences > Snapshots.
  - The lines of Recommended changes to Desktop & Dock settings are also listed, all five, in the Finish setting up sheet from Preferences > General (see Other text).
  - The names of the Mouse, Keyboard and WinShot chapters also name the Preferences buttons that open them (see Other text).

---

## Chapter: Welcome

### 1. Permissions

[Banners: Accessibility, Screen Recording]

- **Accessibility** is required. It lets Zonogy move and resize windows and respond to its shortcuts.
- **Screen Recording** is optional. It is used only for the thumbnails of WinShot snapshots.

Granting a permission restarts Zonogy, and this tour returns to this page.

#### Recommended changes to Desktop & Dock settings

- **Minimize windows using:** Scale Effect. Zonogy minimizes often, and Scale is quicker.
- **Minimize windows into application icon:** on, so minimized windows do not fill the Dock.
- **Drag windows to left or right edge of screen to tile:** off. It interferes with dropping windows on a New Zone Bar.
- **Displays have separate Spaces:** on (the macOS default).
- **Stage Manager:** off. Zonogy takes its place.

[Button: Open Desktop & Dock Settings…]

### 2. Zones

Scene captions (`zones`):
- Label: New Zone Bar
- Label: Empty zone
- Caption: Click a New Zone Bar to add a zone
- Caption: Click × on an empty zone to remove it

An empty zone shows a placeholder that holds the space for a window. Click a New Zone Bar at the side of the display to add a zone, and × on an empty zone to remove it.

> Try it: Click a New Zone Bar, then × on the new zone. A bar disappears once no more zones can be added on its side.

### 3. The destination zone

Scene captions (`destination`):
- Label: Reply
- Caption: Any new window, like an email reply, opens in the destination zone
- Caption: The destination then moves to another empty zone
- Caption: When every zone is full, new windows open in the floating zone

The next window opens in the destination zone, marked by a glow.

When every zone is full, new windows float above the tiles.

> Try it: Minimize a window with {minimize}, then open a new window in any app, such as an email reply.

### 4. Finding windows

Scene captions (`finding`):
- Caption: CmdTab switches between windows, most recent first
- Caption: Or hover over a Dock icon and pick one of its windows

- **Launcher ({launcher}):** type to find any app or window. `Tab` lists an app's windows.
- **CmdTab ({cmdtab}):** switches between windows, not apps, most recent first.
- **Dock:** click an icon for the app's main or most recently used window, or hover to choose among its windows. Hold `Shift` for the normal Dock, for example to rearrange icons.

> Try it: Hover over a running app's Dock icon.

### 5. More to discover

- **Floating Zone Bar (bottom edge):** click it to float the next window above the tiles, or drop a window on it.
- **Drag a Dock icon, notification, file, link, or email** onto an empty zone, a New Zone Bar, or the Floating Zone Bar to open it there.
- **Hold `Option`** while choosing an app in the Launcher, or dragging its Dock icon onto a zone, to open a new window of that app.

#### Zonogy menu

[Picture: zonogy-menu]
→ **Should Zonogy ignore a window, or stop ignoring one?** Choose this to see why and to add an exception (added to Preferences > Exceptions).
→ **This tour** is under Help.

---

## Chapter: Mouse

### 1. Moving and resizing

Scene captions (`moving`):
- Caption: Drag a window onto another zone: the two windows swap
- Caption: Drag the bar between zones to resize them
- Caption: A window too big for its zone slides into view while you use it

Drag a window onto another zone to move it there. A window already there swaps places.

To resize zones, hover between two zones and drag the bar that appears. Resizing a window by its own edge lasts only until you switch windows.

A window too big for its zone slides fully into view while you use it.

> Try it: Drag a window onto another zone.

### 2. Any zone as the destination

Scene captions (`replace`):
- Keycap: {gesture click}
- Caption: Hold the modifier keys and click a zone to make it the destination
- Caption: The next window opens there, and the one it replaces is minimized
- Caption: Do the same on Mail itself, and the reply takes Mail's place

Hold {gesture keys} and click a zone to make it the destination, even if a window is in it. The next window replaces that window, which is minimized.

> Try it: Hold {gesture keys} and click a window, then open a new window, such as an email reply.

### 3. Dragging with the modifier keys

Scene captions (`modifier-drag`):
- Keycap: {gesture keys}
- Caption: Hold the modifier keys and drag a window by any part
- Caption: Release them, then tap them: the window floats
- Caption: Do the same with a floating window to drop it onto a full zone

Hold {gesture keys} and drag any part of a window to move it, as if by its title bar.

While dragging, each tap of {gesture keys} switches between tiling and floating.

> Try it: Hold {gesture keys} and drag a window by its middle, then release {gesture keys} and tap it.

---

## Chapter: Keyboard

### 1. Adding and removing zones

Scene captions (`keyboard-zones`):
- Keycap: {add zone}
- Keycap: {minimize}
- Caption: Add a zone: it opens empty, with the Launcher in it
- Caption: Minimize a window: its zone stays, with the Launcher open
- Caption: Minimize again to remove the zone

Press {add zone} to add a zone. It opens empty, with the Launcher in it.

Press {minimize} to minimize the focused window. Its zone stays, with the Launcher open; press {minimize} again to remove the zone. The same goes for `⌘W`, which closes the window.

> Try it: Press {add zone}, pick a window in the Launcher, then press {minimize} twice.

### 2. One zone

Scene captions (`keyboard-one-zone`):
- Keycap: {one zone}
- Caption: Keep only the focused window's zone
- Caption: It fills the display, and the other windows are minimized

Press {one zone} to keep only the focused window's zone, or hold {gesture keys} and double-click a window. The window fills the display, and the other windows are minimized.

> Try it: Click a window, then press {one zone}.

### 3. Clearing the display

Scene captions (`keyboard-clear`):
- Keycap: {clear}
- Caption: Clear the display: every window is minimized, and the zones stay
- Caption: Clear it again to go back to one zone

Press {clear} to clear the display: every window on it is minimized, and its zones stay. Press it again to go back to one zone.

> Try it: Press {clear} twice, then pick a window in the Launcher.

### 4. Stepping between zones

Scene captions (`keyboard-stepping`):
- Keycap: {navigation keys}
- Caption: Hold the modifier keys and press arrows: a circle steps between zones
- Caption: Release on an empty zone to make it the destination, with the Launcher
- Caption: Release on a window's zone to focus that window

Hold {navigation keys} and press an arrow key. A circle marks a zone, and each arrow steps it to the next zone in that direction.

Jump keys take the circle straight to a zone or display (Preferences > Shortcuts).

Release {navigation keys} to focus this zone's window, or to make this zone the destination if it is empty.

> Try it: Hold {navigation keys}, press an arrow or two, then release.

### 5. Acting on this zone

Scene captions (`keyboard-acting`):
- Keycap: {navigation keys}
- Keycap: {move key}
- Keycap: {add key}
- Caption: With the circle on a zone, the move key brings your window into it
- Caption: The add key adds a zone there, ready to fill

While still holding {navigation keys}, these keys act on the circle's zone (`esc` cancels):

- **{move key}** moves the focused window into this zone.
- **{launcher key}** makes this zone the destination and opens the Launcher.
- **{add key}, {remove key}, {minimize key}** add a zone, remove this zone, and minimize its window.

> Try it: Hold {navigation keys}, step to another zone, and press {move key}.

---

## Chapter: WinShot

### 1. WinShot snapshots

Scene captions (`winshot-switching`):
- Caption: The chooser shows saved arrangements, most recent first
- Caption: Restoring one brings back its zones and its windows
- Caption: A window can be part of several arrangements

A snapshot records which windows are in which zones on a display. Switching to it brings the whole arrangement back: the zones, and the windows in them.

The same window can be part of several snapshots.

[Checkbox: Enable WinShot]

[Status: Thumbnails need Screen Recording permission (see Preferences > General)]

### 2. Saving snapshots

Save the arrangement on the active display with {save snapshot}, or with Save Snapshot in the Zonogy menu.

Zonogy can also save automatically (Preferences > Snapshots):

- **Before Clear/Reset Zones or restoring a snapshot:** saves the previous arrangement.
- **After every change:** saves the new arrangement.

> Try it: With WinShot on, press {save snapshot} to save this arrangement.

### 3. Switching snapshots

Scene captions (`winshot-display`):
- Caption: Drag a snapshot to another display to open its arrangement there

Hold {chooser hold} and tap {chooser tap} to open the chooser on the active display, and tap again to step through its snapshots, most recent first. Release to restore the selected snapshot.

- **Click a thumbnail** to restore it, or its × to delete it.
- **Drag a thumbnail to another display** to open the arrangement there.

> Try it: Save two arrangements, then hold {chooser hold}, tap {chooser tap} twice, and release.

---

## Other text

### The tour window

- Window title: Zonogy Tour
- Strip along the top: every chapter's name, with a dot for each of the current chapter's pages after its name (hovering over a dot shows its page's title)
- Buttons: Back, Continue (on a chapter's first page, Back opens the previous chapter's last page; on a chapter's last page, Continue opens the next chapter; the last chapter ends with Done). ← and → turn the pages too.

### Check marks and crosses

- Recommended changes to Desktop & Dock settings, on Permissions, lists only the settings not yet as recommended when the page opens, and is left out while all are. Each line starts with a red cross in place of a bullet. A setting changed while the page shows stays listed until the page opens again.
- In the Finish setting up sheet, every line is listed, starting with a green check mark while its setting is as the line recommends and a red cross while not. The marks follow System Settings as it changes.
- Legend above the sheet's list: ✓ Set, ✗ Not set

### Finish setting up (a sheet from Preferences > General)

- Opened by: Details… on the Desktop & Dock banner
- Text above the list: These settings in System Settings > Desktop & Dock are recommended.
- The list: all five lines of Recommended changes to Desktop & Dock settings (see Permissions)
- Button below the list: Open Desktop & Dock Settings…
- Text below that: More suggestions, such as remapping Caps Lock, are in the README.
- Buttons at the end: Open Additional Suggestions…, then Done (closes the sheet)

### Where the tour is opened from

- By itself: the Welcome chapter on the first launch, and its Permissions page after Zonogy restarts while that page shows (Zonogy restarts itself once Accessibility is granted, and System Settings offers to quit and reopen it once Screen Recording is)
- Help menu: Zonogy Tour... (reopens the tour at the page last shown)
- Preferences > Shortcuts, buttons: Mouse Tour… and Keyboard Tour… (open the Mouse and Keyboard chapters)
- Preferences > Snapshots, button: WinShot Tour… (opens the WinShot chapter)

### Permission banners (shared with Preferences > General)

- Accessibility, granted: Accessibility permission granted
- Accessibility, missing: Accessibility permission required
- Screen Recording, granted: Screen Recording permission granted (for WinShot Snapshots)
- Screen Recording, missing: Screen Recording permission not granted (for WinShot Snapshots)
- Button on each: Open Settings…
- Line below the banners, on macOS 27.3 and later while Accessibility is missing: When System Settings asks, click Override System Protections. Zonogy arranges the windows of all your apps, so Choose Apps is not enough.
- Small gray line below the banners, while one is missing: Already on in System Settings? Remove Zonogy with − and add it again.
- On macOS 27.3 and later, the Accessibility banner and the first bullet of Permissions say System & App Protection Override in place of Accessibility, the name System Settings gives it there.

### Scene descriptions (read by VoiceOver, never shown)

- `zones`: Zones in Zonogy. A bar on each side edge of the display adds a tiling zone there. A new zone is empty: it shows a placeholder, with the Launcher open in it to pick a window for it. Clicking the placeholder's close button removes the zone.
- `destination`: The destination zone in Zonogy. One empty zone is the destination, marked by a glow: replying to an email in Mail opens the reply there. The destination then moves to another empty zone, where the next reply opens. When every zone is full, a new window floats above the tiles.
- `replace`: Making an occupied zone the destination in Zonogy. With every zone full, holding the modifier keys and clicking a window makes its zone the destination, marked by a glow. Replying to an email in Mail then opens the reply there, and the window it replaces is minimized. Doing the same on Mail itself makes the next reply take Mail's place.
- `finding`: Finding windows in Zonogy. CmdTab lists windows, most recent first, and the one chosen fills the empty destination zone. Hovering over a Dock icon lists that app's windows, and the one clicked fills the zone.
- `moving`: Moving and resizing in Zonogy. Dragging a window onto another zone moves it there, and the window in that zone takes its place. Dragging the bar between two zones resizes them, and their windows follow. A window that can't shrink to its zone runs off the display's edge, and slides fully into view while it is in use.
- `modifier-drag`: Dragging with the modifier keys in Zonogy. While the modifier keys are held, a window can be dragged by any part, as if by its title bar. Releasing them and tapping them mid-drag floats a tiled window, and its zone is left empty. A floating window dragged the same way can be dropped onto a full zone, whose window is minimized.
- `zonogy-menu` (the picture in the Zonogy menu part of More to discover): The Zonogy menu, opened from Zonogy's icon in the menu bar.
- `keyboard-zones`: Adding and removing zones with the keyboard in Zonogy. A shortcut adds a zone, which opens empty, with the Launcher in it. Minimizing a window leaves its zone in place, empty, with the Launcher open; minimizing again removes the zone.
- `keyboard-one-zone`: Keeping one zone with the keyboard in Zonogy. A shortcut keeps only the focused window's zone: the window fills the display, and the other windows are minimized.
- `keyboard-clear`: Clearing a display with the keyboard in Zonogy. A shortcut minimizes every window on the display, and its zones stay, empty, with the Launcher open in one. Pressed again, it resets the display to one zone.
- `keyboard-stepping`: Stepping between zones with the keyboard in Zonogy. While the modifier keys are held, each arrow key moves a circle to the next zone in that direction. Releasing over an empty zone makes it the destination and opens the Launcher there. Releasing over a window's zone focuses that window.
- `keyboard-acting`: Acting on a zone with the keyboard in Zonogy. While the modifier keys are held and the circle is on a zone, one key moves the focused window into that zone, swapping with the window there, and another adds a zone under it, where the Launcher opens.
- `winshot-switching`: WinShot snapshots in Zonogy. The chooser shows a timeline of saved window arrangements, most recent first. Restoring one brings back its zones and its windows. The same window can be part of several arrangements.
- `winshot-display`: Opening a WinShot snapshot on another display. Dragging a snapshot's thumbnail from the chooser onto another display opens that arrangement there, fitted to that display.
