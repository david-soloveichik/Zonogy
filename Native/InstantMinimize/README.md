# Dock patch and helper

The Dock patch ("Patch Dock" in Zonogy's preferences) disables window minimize and restore animations across all applications, and keeps floating windows above tiled windows, by injecting a payload into Dock. It is named Instant Minimize after its first use. The implementation is based on [instantmini](https://github.com/Razboy20/instantmini), with its Mach injection technique adapted from [yabai](https://github.com/koekeishiya/yabai). Apple Silicon required.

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

`Zonogy-helper` loads the payload into the current user's Dock (needs administrator approval). It verifies its target before loading, then returns a JSON report describing whether loading and verification succeeded and any errors.

The helper uses the bundled Mach loader when the `-arm64e_preview_abi` boot argument is enabled. Otherwise, it uses LLDB, which requires Apple's Command Line Tools.

For Zonogy's preferences, restart behavior, and crash recovery, see [SPECIFICATION.md](../../specs/SPECIFICATION.md).

Diagnostics appear in the macOS unified log under `com.dsemeas.zonogy`. Payload messages use the `InstantMinimizePayload` category.

## How the patch works

Loading `payload.dylib` finds the instructions and methods that set animation durations in Dock's memory, and keeps what Dock has there; it changes only the Space lifetime below. Zonogy then turns the change below on and off through the payload's command server; turning it off puts Dock's own instructions and methods back. Dock's other threads are suspended while an instruction changes, since its page is briefly not executable.

Dock uses different animation paths depending on “Minimize windows into application icon”:

- **Enabled:** The payload finds the ARM64 instructions that select the Genie, Scale, and Suck effect durations and replaces them with instructions that set the duration to zero. It patches both minimize and restore.
- **Disabled:** The payload overrides `-[DockBar effectDur]` to return zero, covering windows that minimize into separate Dock thumbnails.

From load, the payload also wraps `-[Spaces prepareWindowForMinMax:duration:]`, keeping Dock’s temporary minimize/restore Space alive for at least 0.25 seconds. Without this minimum, quitting an application with a minimized window and relaunching it can leave that window inaccessible: macOS treats it as being in another (hidden) Space. The minimum changes nothing while Dock's own durations apply, so the wrapper stays in even while animations run.

`dock_commands.m`, linked into the same payload, serves Zonogy's commands over a socket in the user's temporary folder: its ping reply carries a version, so that Zonogy can tell it from a server kept from an earlier version; it turns the change above on and off; and from inside Dock it can change another application's window sub-level, which keeps floating windows above tiled windows (see **Floating windows above tiled windows** in SPECIFICATION.md). The payload's verification requires the server, since Zonogy makes every change through it. Any process running as the same user can send these commands; they are limited to turning the animation change on and off and to moving a window between the normal and the lower layer.

## Development checks

`swift build` does not build these tools. After changing anything in this folder, run `bash scripts/build-instant-minimize.sh`: it builds and signs them in `.build/InstantMinimize`, where `swift build` runs load them from, and until then those runs keep using the old tools. The app packaging script always builds them into `Contents/Helpers/InstantMinimize`. Dock keeps the payload it has loaded until it restarts, so turn Patch Dock off and on to load a rebuilt one.

The native tests below cover finding, switching, and verifying the duration sites, and helper command handling. They run separately from Zonogy's `--self-test` and do not inject into Dock:

```sh
mkdir -p .build/InstantMinimize
xcrun clang -Wall -O2 -framework Cocoa Native/InstantMinimize/Tests.m -o .build/InstantMinimize/native-tests
.build/InstantMinimize/native-tests
xcrun clang -Wall -O2 -framework Foundation Native/InstantMinimize/HelperTests.m -o .build/InstantMinimize/helper-tests
.build/InstantMinimize/helper-tests
```
