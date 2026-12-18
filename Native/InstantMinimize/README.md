# Dock patch and helper

The Dock patch ("Patch Dock" in Zonogy's preferences) disables window minimize and restore animations across all applications, and keeps floating windows above tiled windows, by injecting a payload into Dock. It is named Instant Minimize after its first use. The implementation is based on [instantmini](https://github.com/Razboy20/instantmini), with its Mach injection technique adapted from [yabai](https://github.com/asmvik/yabai). It requires an Apple Silicon Mac running macOS 27.

SIP must be partially disabled ([yabai’s SIP instructions](https://github.com/asmvik/yabai/wiki/Disabling-System-Integrity-Protection)):

1. Turn computer off
2. Press and hold the power button until "Loading startup options" appears.
Click Options, then click Continue.
3. In the menu bar, choose Utilities, then Terminal
4. Disable Filesystem Protections, Debugging Restrictions and NVRAM Protection:
`csrutil enable --without fs --without debug --without nvram`
5. Reboot
6. Enable non-Apple-signed arm64e binaries:
`sudo nvram boot-args=-arm64e_preview_abi`
7. Reboot again

`Zonogy-helper` loads the payload into the current user's Dock (needs administrator approval). It verifies its target before loading, then returns a JSON report describing whether loading and verification succeeded and any errors. The helper uses the bundled Mach loader when the `-arm64e_preview_abi` boot argument is enabled. Otherwise, it uses LLDB, which requires Apple's Command Line Tools.

If Dock restarts while Zonogy is running, Zonogy loads the payload into the new Dock. If loading fails in a way that may have changed Dock, Zonogy restarts Dock to remove any partial patch. Zonogy then stops trying, so that it cannot restart Dock over and over, until "Patch Dock" is turned off and on.

A patch outlives Zonogy when Zonogy quits with "Keep Dock patched after quitting" on, or crashes: Dock keeps it, with animations as they were, until Dock next restarts. When Zonogy launches and the Dock process it patched is still running, it resumes that patch instead of loading it again, without asking for approval. A patch kept from an earlier version may not answer this version's commands: Zonogy then leaves it as it is, and the Experimental tab says the patch is not answering until "Patch Dock" is turned off and on.

For the settings, and when Zonogy restarts Dock, see **Patching Dock** in [SPECIFICATION.md](../../specs/SPECIFICATION.md).

Diagnostics appear in the macOS unified log under `com.dsemeas.zonogy`. Payload messages use the `InstantMinimizePayload` category, and the command server's use `DockCommands`.

## How the patch works

The payload runs inside Dock and does two things for Zonogy: it turns minimize and restore animations off, and it keeps floating windows above tiled windows. Both have to happen inside Dock: animation durations are part of Dock's own code, and only Dock may change how another application's windows stack. Zonogy asks for each change (on/off) through the payload's command server (see **Commands** below).

### Turning animations off and on

The payload turns animations off by setting their durations to zero, and back on by restoring Dock's original code. Dock uses different animation paths depending on “Minimize windows into application icon”:

- **Enabled:** The payload finds the ARM64 instructions that select the Genie, Scale, and Suck effect durations and replaces them with instructions that set the duration to zero. It patches both minimize and restore.
- **Disabled:** The payload overrides `-[DockBar effectDur]` to return zero, covering windows that minimize into separate Dock thumbnails.

Each change is made on a copy of the affected code page, which then replaces the original in one step, so Dock keeps running normally throughout. If Dock does not confirm a change, its code may be only partly changed. Zonogy then restarts Dock, as for a failed load, and stops trying until "Patch Dock" is turned off and on.

From load, the payload also wraps `-[Spaces prepareWindowForMinMax:duration:]`, keeping Dock’s temporary minimize/restore Space alive for at least 0.25 seconds. Without this minimum, quitting an application with a minimized window and relaunching it can leave that window inaccessible: macOS treats it as being in another (hidden) Space. The minimum changes nothing while Dock's own durations apply, so the wrapper stays in even while animations run.

### Keeping floating windows above tiled windows

Within its window level, each window has a sub-level, and windows in a lower sub-level always stay below the others. Zonogy changes sub-levels rather than levels, as [yabai](https://github.com/asmvik/yabai) does for its tiled windows (yabai calls them sub-layers): raising the floating window's level would hide its own sheets behind it, while a lower sub-level leaves every window's level, and its sheets, as they were.

Zonogy has the payload put every tiled window and every placeholder in a lower sub-level (-20, set with `SLSSetWindowSubLevel` on Dock's own window-server connection). A tiled window then stays below the floating window whatever brings it forward, a click included. (An application that raises its own window's level can still put that window above.) Placeholders share the tiled windows' sub-level, so that a tiled window extending into an empty zone (ActiveFit, Sticky Resize) still covers that zone's placeholder. See **Floating zone windows always on top** in SPECIFICATION.md.

When the option or the patch goes off, or Zonogy quits, Zonogy has the payload return those windows to the normal sub-level. After a Zonogy crash, the next launch with the option on returns every other window Zonogy manages to the normal sub-level. If Dock does not answer, Zonogy treats that window's sub-level as unknown and sends the change again on its next pass. Nothing needs undoing, since a sub-level change cannot be left half done. And if a tiled window still ends up above the floating window, Zonogy's usual rule minimizes the covered floating window.

### Commands

`dock_commands.m`, linked into the same payload, serves Zonogy's commands over a socket in the user's temporary folder. Its ping reply carries a version, so that Zonogy can tell it from a server kept from an earlier version. The payload's verification requires the server, since Zonogy makes every change through it. Any process running as the same user can send these commands. They are limited to turning animations off and on, and to moving a window between the normal and the lower sub-level.

## Development checks

`swift build` does not build these tools. After changing anything in this folder, run `bash scripts/build-instant-minimize.sh`: it builds and signs them in `.build/InstantMinimize`, where `swift build` runs load them from, and until then those runs keep using the old tools. The app packaging script always builds them into `Contents/Helpers/InstantMinimize`. Dock keeps the payload it has loaded until it restarts, so turn "Patch Dock" off and on to load a rebuilt one.

The native tests below cover finding, switching, and verifying the duration sites, and helper command handling. They run separately from Zonogy's `--self-test` and do not inject into Dock:

```sh
mkdir -p .build/InstantMinimize
xcrun clang -Wall -O2 -framework Cocoa Native/InstantMinimize/Tests.m -o .build/InstantMinimize/native-tests
.build/InstantMinimize/native-tests
xcrun clang -Wall -O2 -framework Foundation Native/InstantMinimize/HelperTests.m -o .build/InstantMinimize/helper-tests
.build/InstantMinimize/helper-tests
```
