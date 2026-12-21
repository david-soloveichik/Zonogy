#!/usr/bin/env python3
"""Generates Resources/Tour/zones.svg, the scene on the Welcome chapter's Zones page.

Two tiled windows share the display. The pointer minimizes the right window and chooses a different one in
the Launcher that opens in its place. The left window and the dividing line stay put throughout the loop.

Usage: python3 scripts/tour-zones-animation.py Resources/Tour/zones.svg
"""
import sys

from animation_common import Timeline, center, launcher, launcher_origin, placeholder, row_center
from tour_common import (LEFT, RESTART_COVER, RIGHT, Pointer, arriving, arriving_window, destination_indicator,
                         hidden, inactive_lights, label, new_zone_bar, panel, shown, window, write_scene)

DUR = 8.4  # loop length, seconds, before PAUSES lengthens its still stretches
T_STILL = 3.7  # the Launcher in the emptied zone
TITLE = (
    "Zones in Zonogy. Two windows sit side by side. When you minimize the window on the right, the Launcher "
    "opens in the empty zone. The window you choose fills that zone. The window on the left stays put."
)
CAPTIONS = (
    ("Minimize a window and its zone stays in place", .3, 3.8),
    ("Pick any window in the Launcher to fill the zone", 4.1, 7.1),
)

ROWS = (("orange", 96, 52), ("blue", 116, 62), ("green", 86, 48), ("pink", 104, 56))
MINIMIZE, PICK = 1.8, 5.4
RESTART = 7.4
OPENING = RESTART + RESTART_COVER / 2  # return to the first window while the scene is covered
REST = (RIGHT[0] + 240, RIGHT[1] + 295)
FIRST_ROW = (launcher_origin(RIGHT)[0] + 90, row_center(RIGHT, 0))


def build(path):
    tl = Timeline(DUR, T_STILL)
    pointer = Pointer(tl, REST)
    pointer.move(.8, MINIMIZE - .15, (RIGHT[0] + 26, RIGHT[1] + 11))  # yellow minimize button
    pointer.click(MINIMIZE)
    pointer.move(2.15, 2.6, (RIGHT[0] + 48, RIGHT[1] + 92))  # clear the empty zone's ×
    pointer.move(4.35, PICK - .2, FIRST_ROW)
    pointer.click(PICK)
    pointer.move(PICK + .7, PICK + 1.3, REST)
    pointer.tracks()

    hidden(tl, "original", MINIMIZE + .05, OPENING)
    shown(tl, "empty", MINIMIZE + .15, PICK + .2)
    panel(tl, "launcher", RIGHT, MINIMIZE + .35, PICK + .05)
    shown(tl, "name", MINIMIZE + .7, PICK)
    arriving(tl, "picked", RIGHT, (launcher_origin(RIGHT)[0] + 26, FIRST_ROW[1]), PICK + .1, OPENING, .001)

    x, y = center(RIGHT)[0], launcher_origin(RIGHT)[1]
    content = [
        window(LEFT, "purple"), inactive_lights("inactive", LEFT),
        f'<g class="original">{window(RIGHT, "blue")}</g>',
        f'<g class="empty">{placeholder("ph", RIGHT)}{destination_indicator(RIGHT)}</g>',
        new_zone_bar("left"), new_zone_bar("right"),
        launcher("launcher", RIGHT, ROWS, running=("orange", "blue")),
        label("name", "Launcher", (x, y - 56), (x, y)),
        arriving_window("picked", RIGHT, "orange"),
        pointer.svg(),
    ]
    write_scene(path, TITLE, "scripts/tour-zones-animation.py", tl, content, CAPTIONS, restart_at=RESTART)


if __name__ == "__main__":
    build(sys.argv[1])
