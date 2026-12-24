#!/usr/bin/env python3
"""Generates docs/images/experimental-minimize.svg, the picture of "Disable minimize and restore animations
system-wide" on the Experimental Features page (docs/experimental-features.md).

Two displays side by side play the same steps at the same time: the pointer minimizes the right window, then picks
its app in the Launcher that opens in the emptied zone, and the window returns. On the left the feature is off, so
macOS shrinks the window into its Dock icon, which the Launcher waits for, and grows it back out. On the right it is
on, so the window goes and returns at once, and the Launcher opens sooner.

Usage: python3 scripts/experimental-minimize-animation.py docs/images/experimental-minimize.svg
"""
import sys

from animation_common import (EIO, FONT, FRAME, GAP, Timeline, at, center, columns, dock, dock_origin, document,
                              icon_center, launcher, launcher_origin, menubar, n, opacity, placeholder, row_center,
                              wallpapers)
from tour_common import (PAUSES, Pointer, arriving_window, destination_indicator, during, inactive_lights, panel,
                         window)

W, H = 1240, 456
S = (34, 26, 552, 345)  # the left display's screen
ACROSS = 620  # from the left display to the right one, drawn the same
DUR = 5.8  # loop length, seconds, before PAUSES lengthens its still stretches
T_STILL = 2.35  # frame shown where CSS animations don't run: the Launcher in the emptied zone
TITLE = (
    "Minimizing without animations in Zonogy. Two displays side by side. On each, a window is minimized, the "
    "Launcher opens, and the window is restored from it. With the feature off, macOS first shrinks the window into "
    "the Dock, and later expands it back out. With the feature on, it disappears and reappears immediately, so the "
    "Launcher opens sooner."
)

_top, _h, _cw, (_left, _right) = columns(S, dock_origin(S)[1] - GAP)
LEFT, RIGHT = (_left, _top, _cw, _h), (_right, _top, _cw, _h)  # the two zones
APP = "blue"
ROWS = ((APP, 116, 62), ("orange", 96, 52), ("green", 86, 48), ("pink", 104, 56))  # the Launcher's rows
MINIMIZE, PICK = 1.5, 3.4  # clicks: the right window's minimize button, then the Launcher's first row
# How long the window takes to go or return: with the animation, between Dock's Scale (.25) and Genie (.5) effects.
TAKES = {"off": .4, "on": .001}
REST = (RIGHT[0] + 175, RIGHT[1] + 200)  # pointer rest point


def dock_trip(tl, name, takes):
    """The right window leaves for its Dock icon and returns, fading only near the icon. Once it is gone, its zone
    shows as empty, and the Launcher opens there."""
    icon, middle = icon_center(S, APP), center(RIGHT)
    docked, home = at(icon[0] - middle[0], icon[1] - middle[1], .06), at(0, 0)
    gone, back = MINIMIZE + .05, PICK + .1
    tl.track(name + "mv", [(gone, home, EIO), (gone + takes, docked), (back, docked, EIO), (back + takes, home)],
             origin=middle)
    tl.track(name + "fd", [(gone + .7 * takes, opacity(1)), (gone + takes, opacity(0)), (back, opacity(0)),
                           (back + .3 * takes, opacity(1))])
    during(tl, name + "empty", (gone + takes, back + takes))
    panel(tl, name + "lc", RIGHT, gone + takes + .05, PICK + .05)


def display(name, pointer):
    """What the left display shows, with the right window's trips to the Dock taken as `name` says (see TAKES)."""
    return "\n".join([
        wallpapers((S,)), menubar(S), dock(S),
        window(LEFT, "orange"), inactive_lights("inactive", LEFT),
        f'<g class="{name}empty">\n{placeholder("ph", RIGHT)}\n{destination_indicator(RIGHT)}\n</g>',
        arriving_window(name, RIGHT, APP),
        launcher(name + "lc", RIGHT, ROWS, running=(APP, "orange")),
        pointer.svg(),
    ])


def name_below(text, x):
    """A display's name, sized like the captions of the other scenes (see captions)."""
    return (f'<text x="{n(x)}" y="{n(S[1] + S[3] + FRAME + 45)}" text-anchor="middle" font-family="{FONT}" '
            f'font-size="{n(W / 40)}" font-weight="500" fill="#e6eaf2">{text}</text>')


def build(path):
    tl = Timeline(DUR, T_STILL)
    pointer = Pointer(tl, REST)
    pointer.move(MINIMIZE - .9, MINIMIZE - .15, (RIGHT[0] + 26, RIGHT[1] + 11))
    pointer.click(MINIMIZE)
    pointer.move(PICK - .9, PICK - .15, (launcher_origin(RIGHT)[0] + 90, row_center(RIGHT, 0)))
    pointer.click(PICK)
    pointer.move(PICK + 1, PICK + 1.6, REST)
    pointer.tracks()
    for name, takes in TAKES.items():
        dock_trip(tl, name, takes)

    content = [display("off", pointer), f'<g transform="translate({ACROSS},0)">', display("on", pointer), "</g>"]
    names = [name_below(text, center(S)[0] + across) for text, across in (("Feature off", 0), ("Feature on", ACROSS))]
    screens = (S, (S[0] + ACROSS, *S[1:]))
    with open(path, "w") as f:
        f.write(document((W, H), TITLE, "scripts/experimental-minimize-animation.py", screens, tl.style(PAUSES), content,
                         "\n".join(names), fluid=True))


if __name__ == "__main__":
    build(sys.argv[1])
