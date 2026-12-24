# Experimental Features

Zonogy has two experimental features that only work with part of macOS's System Integrity Protection (SIP) turned off. Each has its own checkbox in *Preferences* > *Experimental*. They're off by default and require a one-time [setup](#setup).

## Disable minimize and restore animations system-wide

<img src="images/experimental-minimize.svg" alt="Animation: two displays side by side. On each, a window is minimized, the Launcher opens, and the window is restored from it. With the feature off, macOS first shrinks the window into the Dock, and later expands it back out. With the feature on, it disappears and reappears immediately, so the Launcher opens sooner." width="580" />

Turn on *Disable minimize and restore animations system-wide* to make all app windows minimize and restore instantly. This has the effect of speeding up overall window interactions.

## Keep floating zone windows always on top

<img src="images/experimental-floating.svg" alt="Animation: a floating zone window overlaps two tiled windows. It stays on top when you click a tiled window and type in it. When you minimize that window, the Launcher opens on top of everything." width="580" />

Normally, focusing a tiled window minimizes any overlapping floating zone window. Turn on *Keep floating zone windows always on top* so floating zone windows stay in front instead.

With this option on, a floating zone window also stays floating when an overlapping tiling zone empties, rather than moving into it, though you can still drag it there.

## Setup

Both features work by loading a small patch into the macOS Dock. System Integrity Protection (SIP) normally prevents software from modifying system processes like the Dock, so SIP needs to be partially disabled. The setup turns off three of its protections and leaves the rest on:

- Filesystem Protections (`fs`) keep protected system files and folders from being changed, even by an administrator.
- Debugging Restrictions (`debug`) keep programs from inspecting or modifying running system processes, such as the Dock.
- NVRAM Protections (`nvram`) keep low-level startup settings from being changed, such as the boot-args in step 3 below.

While partially disabling SIP can in principle make your Mac less secure, it's necessary for some apps that modify system UI behavior or add features to the Dock or Finder, such as [yabai](https://github.com/asmvik/yabai) and [TotalFinder](https://totalfinder.binaryage.com/apple-silicon).

You need an Apple Silicon Mac running macOS 27 (other major versions aren't supported). The setup steps match [yabai's](https://github.com/asmvik/yabai/wiki/Disabling-System-Integrity-Protection):

1. Shut down your Mac, then press and hold the power button until "Loading startup options" appears. Click *Options*, then *Continue*.
2. Open *Utilities* > *Terminal* in the menu bar and run `csrutil enable --without fs --without debug --without nvram`. This turns off the three protections above. It warns that this is an unsupported configuration, which is expected.
3. Restart, open Terminal, and run `sudo nvram boot-args=-arm64e_preview_abi`. This lets macOS load third-party code, like this patch, into system processes. It also replaces any boot-args you've set before.
4. Restart again, open *Preferences* > *Experimental*, and turn on *Patch Dock*. Then choose the features you want (*Disable minimize and restore animations system-wide* is already checked).

A few things to know once they're on:

- macOS asks for administrator approval whenever Zonogy loads the patch, including after every login. The prompt may mention "Developer Tools Access".
- Turning off *Patch Dock* or quitting Zonogy restarts the Dock and unminimizes all windows. Turn on *Keep Dock patched after quitting (until Dock restarts)* to avoid that when quitting.
- Before changing anything, the patch checks that it recognizes the Dock's code. If a macOS update breaks compatibility, Zonogy restarts the Dock without the patch and shows an error in *Preferences* > *Experimental*.
- If you've installed iPhone or iPad apps from the App Store on your Mac, they may not open while SIP is partially disabled.

To undo this setup, turn off *Patch Dock*, run `sudo nvram -d boot-args` in Terminal, then repeat steps 1 and 2 using `csrutil enable` and restart.

See the [developer README](../Native/DockPatch/README.md) for how the patch works.
