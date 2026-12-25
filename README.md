# <img src="docs/images/icon.png" alt="" height="48" align="absmiddle" hspace="4" /> Zonogy

Zonogy is an opinionated, zone-based window manager for macOS that also rethinks app launching, virtual desktops, and more. It is open source (MIT license).

**[View Zonogy on GitHub →](https://github.com/david-soloveichik/Zonogy)**

Zonogy divides each display into persistent tiling zones plus a floating zone. At any time, at most one zone is the destination for the next window. A keyboard-driven Launcher and hover-over DockMenus let you quickly find any window. Window arrangements can be snapshotted and restored to switch working contexts.

[<img src="docs/images/tour-button.svg" alt="Take the Zonogy tour" height="46" align="absmiddle" />](docs/tour.md)&nbsp; (also in the app, under Help > Zonogy Tour...)

<img src="docs/images/hero-animation.svg" alt="Animation on two displays: minimizing a window, on either display, leaves its zone in place with the Launcher open there, and a window picked in the Launcher fills it; then a window dragged from a Dock icon's DockMenu across both displays replaces the window in a zone." width="580" />

<img src="docs/images/activefit-winshot-animation.svg" alt="Animation: a window too wide for its zone slides into view while focused (ActiveFit) and snaps back when another window is focused; then holding Control-Command and tapping Tab opens the WinShot chooser, a timeline of automatically saved window arrangements; releasing the keys restores the selected one, zones and windows, and switching back works the same way." width="580" />

## Contents

- [Overview](#overview)
- [Core Concepts](#core-concepts)
- [Features](#features)
- [Mouse Controls](#mouse-controls)
- [Default Keyboard Shortcuts](#default-keyboard-shortcuts-configurable)
- [Installation](#installation)
- [Requirements](#requirements)
- [Limitations](#limitations)
- [Per-App Exceptions](#per-app-exceptions)
- [Additional Suggestions](#additional-suggestions)
- [Performance](#performance)
- [Privacy](#privacy)
- [Development](#development)
- [History and Philosophy](#history-and-philosophy)

## Overview

Zonogy rethinks multiple aspects of the operating system UI, including window management, virtual desktops, application/window launching, and interacting with the Dock.

**Window management:** To avoid window clutter, Zonogy defines non-overlapping tiling zones for holding windows. Zones persist even when empty, so the layout stays stable. An additional floating zone on each display can float a window above others without disrupting the tiling zones.

> **Comparison with auto-tiling window managers (e.g., yabai, Amethyst, AeroSpace):** Automatic tiling can feel "twitchy" because every time you open, close, or minimize a window, the entire layout reflows to fill the display. These tools also force all available space to be filled, even when windows have a natural maximum size. Instead, Zonogy "reserves space" for additional windows.

**Virtual desktops**: macOS Spaces only lets a window belong to one space, even when you need the same window across tasks. **WinShot snapshots** let you save and restore layouts that share windows.

**Application/window launching and switching:** Most launchers and Spotlight let you switch to an *application* or a specific *document*, but not a specific *window.* Zonogy's **CmdTab** switches directly between recent windows across all apps. **DockMenus** lets you hover over any Dock icon to pick a specific window of that app, or just click the icon to open the app's "main" or most recently used window. The **Launcher** searches across all apps and windows, supports file and folder shortcuts with optional aliases, and learns from your usage over time.

Drag and drop works intuitively, though differently from native macOS and most window managers: Drag apps from the Dock — along with documents and URLs — directly into a zone to open them there, or drop items onto the New Zone Bar or Floating Zone Bar along the display edges to place them in a new tiling zone or the floating zone. You can also swap windows between zones.

Multiple displays work independently: each display gets its own zones and snapshots. Zonogy also handles native macOS tabs and full-screen windows.

Click the Zonogy icon <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/menubar-icon-dark.png"><img src="docs/images/menubar-icon.png" alt="Zonogy menu bar icon" height="18" /></picture> in the menu bar to open Preferences or quit.

## Core Concepts

### Zones

Each display has 1–4 **tiling zones** that form the main layout, plus a **floating zone** for a single window above the tiles. Empty tiling zones show a placeholder so you can see the structure of your layout and drag content into them. Tiling zones can be resized by dragging the separator between them (which appears on mouse hover), and the windows adjust automatically. See [Resizing Zones vs. Windows](docs/resizing-zones-vs-windows.md) for more detail.

At most one zone is the **destination** at any moment, marked by a glowing indicator. New or unminimized windows open in the destination zone. When no zone is the destination, they are placed into the floating zone on whichever display has focus.

<img src="docs/images/zone-layouts.svg" alt="Two zone layouts: two tiling zones, the empty one showing a placeholder and marked as the destination; and three tiling zones with a window in the floating zone above them." width="580" />

Filling the destination zone advances it to the next empty tiling zone (if available). Emptying a tiling zone makes it the destination automatically. You can also make any tiling zone the destination with `Control-Cmd`-click, or a floating zone by clicking its Floating Zone Bar or `Control-Cmd`-clicking its window.

## Features

- **Launcher** (`Control-Cmd-Space`) — a searchable overlay for switching windows, launching apps, and opening folders or documents. Fuzzy matching with smart ranking: it learns which items you pick for each query and prioritizes them next time. Supports optional short aliases for quick access. The Launcher appears directly in the destination zone where the window will appear — including automatically when a tiling zone is emptied, so you can immediately place the next window there. Hold `Option` while selecting an app row to open a new window of that app instead of activating the existing one.

<img src="docs/images/launcher.webp" alt="Launcher" width="499" /><img src="docs/images/launcher-preferences.webp" alt="Launcher Preferences window" width="580" />

- **CmdTab** (`Cmd-Tab`) — replaces the macOS app switcher with a window switcher. Hold Cmd and tap Tab to cycle windows ordered by recency. The switcher appears directly in the destination zone where the window will appear.

<img src="docs/images/cmdtab.webp" alt="CmdTab" width="425" />

- **WinShot Snapshots** (`Control-Cmd-/` to save, `Control-Cmd-Tab` to browse) — save and restore entire window arrangements and zone layouts; snapshots can also be saved automatically (configurable in Preferences). A visual timeline chooser lets you restore a past snapshot. Drag a thumbnail to another display to open the arrangement there.

<img src="docs/images/winshot-chooser.webp" alt="WinShot Chooser" width="1174" />

- **DockMenus** — hover over any Dock icon to see a list of that app's windows. Click to activate, or drag the icon or a window entry onto a zone to place it there. Shift-click bypasses Zonogy for normal Dock behavior.

<img src="docs/images/dockmenus.webp" alt="DockMenus" width="356" />

- **ActiveFit** — windows that can't shrink to fit their tiling zone are automatically shifted into view when focused (outside of their zone's bounds), then snap back when you move on.
- **Floating zones** — a window in the floating zone stays on top of tiling zone windows: it auto-minimizes when a tiling window it overlaps is focused. If an overlapping tiling zone empties, the floating zone window is promoted into it. Drop a window onto the floating zone to put it in that spot.
- **UnderCovers mode** — reveal the desktop and unmanaged windows. Empty zone placeholders always allow click-through to any desktop icons or unmanaged windows underneath.
- **Keyboard Zone Navigation** — the geometric arrangement of zones makes navigation of zones and windows unambiguous via keyboard.
- **Restores straight into zones** — macOS has no API to place a window before it unminimizes, so with most window managers a restored window first appears in its old spot and then jumps into place. Zonogy instead moves the window into the destination zone before it appears whenever you reopen it through Zonogy (the Launcher, CmdTab, or a Dock click, which DockMenus intercepts) or from its app's notification banner or alert.
- **Two experimental features** — disable minimize and restore animations across all apps, and keep floating zone windows always on top. Enable in Preferences > Experimental. Both require Apple Silicon, macOS 27, and partially disabled SIP. See [Experimental Features](docs/experimental-features.md) for more detail.

## Mouse Controls

| Gesture | Action |
| --- | --- |
| Click New Zone Bar (on the left or right display edge, per the zone layout) | Add a tiling zone on that side |
| Click Floating Zone Bar (on bottom edge of each display) | Set the floating zone as destination; click again (or double-click) to open the Launcher there |
| `Control-Cmd`-click anywhere in a tiling zone (even if occupied) or on a floating zone window | Set that zone as destination |
| `Control-Cmd`-double-click a window | Focus it and collapse its display to one tiling zone |
| Drag resize bar between tiling zones (appears on hover) | Resize adjacent zones |
| Drag window → tiling zone | Move it there, swapping if occupied |
| Drag window → New Zone Bar | Add a tiling zone and place the window in it |
| Drag window → floating zone (its window or bar) | Float it there, swapping if occupied |
| Tap `Control-Cmd` during a window drag | Switch the drag mode between tiling and floating: a tiled window floats, or a floating zone window can replace a tiled one |
| `Control-Cmd`-drag any part of a window | Drag it as if by its title bar. To switch the drag mode, release `Control-Cmd` and tap it |
| Drag file or URL → empty tiling zone, New Zone Bar, or Floating Zone Bar | Open it there in the default app |
| Hold `Control-Cmd` during file or URL drag | Open the file or URL in that zone, replacing the window already there |
| Hold `Shift` during file or URL drag | Drop onto the desktop behind an empty tiling zone (e.g. to move a desktop icon) |
| Drag Dock icon or DockMenu window → zone | Place that window there (or launch the app) |
| Hold `Option` while dragging a Dock icon, DockMenu window, or Launcher app row | Drop on a zone opens a new document/window of that app there (as if `Cmd-N` pressed) |

## Default Keyboard Shortcuts (configurable)

> **Tip:** Most default Zonogy shortcuts use `Control-Cmd` as the modifier. See [Additional Suggestions](#additional-suggestions) below for using [Karabiner-Elements](https://karabiner-elements.pqrs.org/) to remap `Caps Lock` to `Control-Cmd`.

| Shortcut | Action |
| --- | --- |
| `Control-Cmd-=` | Add a tiling zone |
| `Control-Cmd--` | Remove a tiling zone (preferring empty ones, keeping the focused window open) |
| `Control-Cmd-0` | Collapse to one tiling zone, keeping the focused window and minimizing the others on that display. Zooming a window to fill the display, or `Control-Cmd`-double-clicking it, does the same |
| `Cmd-M` | Minimize active window (hold to also remove the tiling zone it emptied); with Launcher open, `Cmd-M` or `Cmd-W` removes the zone (so `Cmd-M` twice = minimize + remove zone, and `Cmd-W` twice = close + remove zone) |
| `Cmd-Tab` | CmdTab window switcher (<code>Cmd-\`</code> cycles current app's windows) |
| `Control-Cmd-/` | Save WinShot snapshot |
| `Control-Cmd-Tab` | Browse WinShot snapshots |
| `Control-Cmd-Arrows` (hold) | Zone navigation: arrows move a blue circle selecting a zone. Release to focus the zone's window, or to make an empty zone the destination. While holding: `Return` moves the focused window into the selected zone (swapping if occupied); `Space` makes the selected zone the destination and opens the Launcher there |
| `Control-Cmd-A/S/D/F/G` (hold) | Zone navigation: jump the circle straight to the top-left/top-right/bottom-left/bottom-right tiling zone (adding it if it doesn't exist), or to the floating zone with `G` |
| `Control-Cmd-J/K/L` (hold) | Zone navigation: jump the circle to the 1st/2nd/3rd display, onto its last-used window |
| `Control-Cmd-Return` | Move focused window to destination (swapping if occupied) |
| `Control-Cmd-\` | Toggle destination with the focused window's zone |
| `Control-Cmd-Space` | Open Launcher in destination zone |
| `Control-Cmd-Escape` | Clear zones on the active display (saving a snapshot first, if enabled). Pressing twice (or holding once) resets to one tiling zone. |

## Installation

1. Download `Zonogy-<version>.dmg` from the [latest release](https://github.com/david-soloveichik/Zonogy/releases/latest), open it, and drag Zonogy into Applications. The app is signed and notarized.
2. On first launch, Zonogy opens a tour that walks you through granting the required Accessibility permission (called *System & App Protection Override* in macOS 27.3 and later), then introduces the main features. In macOS 27.3 and later, when System Settings asks, click *Override System Protections*. Zonogy arranges the windows of all your apps, so *Choose Apps* is not enough. Once you grant permission, the tour's first page links to the recommended Desktop & Dock settings. The WinShot chapter offers optional Screen Recording permission for snapshot thumbnails. Reopen the tour any time from Help > Zonogy Tour... in the menu bar menu. If System Settings shows a permission on but Zonogy still asks for it, remove Zonogy from that list with − and add it again.
3. Zonogy checks for new versions daily (unless turned off).

## Requirements

- **macOS** — Sequoia (15) or later; tested on Sequoia 15.7.3+, Tahoe 26.3+, and Golden Gate 27.0
- **Accessibility Permissions** (called *System & App Protection Override* in macOS 27.3 and later) — required for window management (moving, resizing, and reading window properties via the Accessibility API) and for global keyboard/mouse event monitoring (CmdTab's Cmd-Tab override, shortcuts, and clicking a zone to set the destination)
- **Screen Recording Permissions** — only needed for WinShot, to capture thumbnails for the snapshot chooser.
- **Automation Permissions** — needed to open web links in a new browser window when URLs are dropped onto zones. macOS will prompt you to grant Automation access for each browser individually. This applies to Safari, Chrome, and Edge (which use AppleScript). Firefox uses direct process launching instead and does not require this permission.

## Limitations

- **Not compatible with native macOS Spaces or Stage Manager.** Zonogy is meant to replace these native features.

## Per-App Exceptions

Apps don't expose enough information for Zonogy to always make the right choices about which windows to manage and how. The [Exceptions](docs/preferences-exceptions.md) tab of Zonogy Preferences lets you add per-app overrides.

## Additional Suggestions

- **Highly recommended.** Since Zonogy uses window minimization extensively, I suggest *System Settings* > *Desktop & Dock* > *Minimize windows using*: "Scale Effect" (appears faster than the default Genie), and *System Settings* > *Desktop & Dock* > *Minimize windows into application icon*: on (so minimized windows don't fill up the Dock).
- **Highly recommended.** Since macOS's own edge tiling interferes with dragging windows onto Zonogy's New Zone Bar, I suggest *System Settings* > *Desktop & Dock* > *Drag windows to left or right edge of screen to tile*: off.
- Since Zonogy treats each display independently, I suggest *System Settings* > *Desktop & Dock* > *Displays have separate Spaces*: on (the default).
- Remove the Zoom button floating menu; we won't use the Zoom button for anything other than making the window full-screen.

  ```sh
  $ defaults write -g NSZoomButtonShowMenu -bool no
  $ # to bring it back:
  $ defaults delete -g NSZoomButtonShowMenu
  ```

- Most default Zonogy shortcuts use `Control-Cmd` as the modifier. Using [Karabiner-Elements](https://karabiner-elements.pqrs.org/) to remap `Caps Lock` to `Control-Cmd` is very convenient. The [config I use](docs/karabiner-elements.md) sets this up, and also puts three frequent shortcuts on single keys: tapping `Caps Lock` toggles the destination with the focused window's zone, `F3` clears zones on the active display, and `F4` opens the Launcher.

## Performance

Zonogy is built to stay lightweight and avoid slowing down other apps:

- **Mouse and keyboard input doesn't wait on Zonogy.** Its event taps run on dedicated threads so keystrokes and clicks pass straight through even when Zonogy's main thread is busy.
- **Sparing use of the Accessibility API.** Every window query has to wake the target app for a round trip, so Zonogy caches recent results and skips queries it doesn't need.
- **High-frequency events are throttled.** Mouse drags, zone resizing, and bursts of window or display notifications are batched instead of processed one by one.
- **Cheap logging.** Zonogy uses macOS's unified logging system.

## Privacy

Zonogy has no analytics, telemetry, or accounts.

- **Network:** Zonogy's only automatic request is the daily update check, which downloads the update feed attached to the latest GitHub release (GitHub sees your IP address and Zonogy's version). Turn it off in *Preferences* > *General*.
- **Permissions:** Accessibility lets Zonogy read and arrange windows (their titles appear in the Launcher, CmdTab, and DockMenus) and watch for its shortcuts; it never records what you type in other apps. Screen Recording is used only for WinShot thumbnails, which stay in memory only. Automation is used only to open a dropped link in a new browser window.
- **Stored locally:** settings, per-app exceptions, and Launcher history (your searches, what you picked, and recently used apps, used for ranking), in `~/Library/Application Support/Zonogy` and Zonogy's preferences. Window titles are not stored: when you pick a window, the history records only its app.
- **Logs:** Zonogy logs through the macOS unified log, which keeps most lines in memory for minutes and failures on disk for days. The log names apps, but window titles and the files and links you open through Zonogy appear as `<private>` unless you turn them on in *Preferences* > *Debug*.

## Development

Zonogy is developed with [Claude Code](https://claude.com/product/claude-code) and [Codex](https://openai.com/codex/). The goal is a specification (the `SPECIFICATION*.md` files in the [`specs`](https://github.com/david-soloveichik/Zonogy/tree/main/specs) directory) so clear that it is effectively the high-level code for the program. In the spirit of Knuth's [literate programming](https://www-cs-faculty.stanford.edu/~knuth/lp.html), the specification is written for people to read, with its language polished by hand. It also serves as detailed documentation, covering much more of Zonogy's functionality than this README.

`swift build` builds Zonogy, and `.build/debug/Zonogy --self-test` runs its guardrail tests. The Dock patch's native tools in [`Native/DockPatch`](Native/DockPatch/) are not part of the Swift package: after changing them, run `bash scripts/build-dock-patch.sh` and their native tests (see [that folder's README](Native/DockPatch/README.md)). `scripts/build.sh`, which packages the app, builds them into the bundle itself.

## History and Philosophy

My day job is [teaching and research at UT Austin](https://www.solo-group.link/), but better UI is a long-standing interest. I originally built Zonogy for my own use, and it runs continuously on my machines. The project is unapologetically *opinionated* and reflects how I work. Of course, Zonogy is open source, and contributions, experiments, and personal forks are all welcome.

Beyond giving frustrated Mac users a better option, Zonogy is also a small push against how stagnant window management has become in modern operating systems. For a sharp critique of that inertia, see Scott Jenson's [Are we really going to use the same Desktop UX forever?](https://www.youtube.com/watch?v=V7AfAcQwLW0).

For the curious, the name Zonogy is derived from Greek roots to suggest "the formation of zones."
