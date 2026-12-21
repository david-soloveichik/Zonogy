#!/usr/bin/env python3
"""Generates Resources/Tour/dock-drag.svg, the Mouse chapter's Dragging from the Dock scene.

The green app's Dock icon and a window from the pink app's DockMenu each replace a tiled window.
Dropping the blue app's icon on a New Zone Bar opens its window below the pink one.

Usage: python3 scripts/tour-dock-drag-animation.py Resources/Tour/dock-drag.svg
"""
import sys

from animation_common import EIO, ZBLUE, Timeline, center, drag_pill, icon_center, opacity, overlays, rect
from tour_common import (DM_ROW2, DOCK_ICON, LEFT, NEW_ZONE_BARS, RESTART_COVER, RIGHT, S, Pointer, arriving,
                         arriving_window, bottom_half, dock_menu, label, new_zone_bar, shown, top_half, window,
                         write_scene)

DUR = 16.0  # seconds, before PAUSES lengthens the still stretches
T_STILL = 6.0  # the menu's second window highlighted, for viewers without animation
TITLE = (
    "Dragging from the Dock in Zonogy. Drag an app's Dock icon onto a zone to open its main or last-used "
    "window there. To choose a specific window, hover over the Dock icon and drag the window's name from "
    "the list. If the zone is occupied, Zonogy minimizes the previous window. Drop a Dock icon on a New "
    "Zone Bar to open the app's window in a new zone below the existing one."
)
CAPTIONS = (
    ("Drag a Dock icon to open the app's main or last-used window", .3, 3.55),
    ("Hover over a Dock icon to see the window list", 3.8, 6.1),
    ("Drag the window you want from the list onto a zone", 6.35, 9.8),
    ("Drop the icon or the window's name on a New Zone Bar", 10.1, 14.6),
)

REST = (LEFT[0] + 245, LEFT[1] + 270)
ICON_DRAG, ICON_DROP = (1.4, 2.5), 2.8
MENU_DRAG, MENU_DROP = (6.85, 8.1), 8.45
BAR_DRAG, BAR_DROP = (11.2, 12.4), 12.95
BAR = NEW_ZONE_BARS["left"]
ADDED = bottom_half(LEFT)
RESTART = 15.0
OPENING = RESTART + RESTART_COVER / 2  # reset the scene while covered


def add_zone(tl, hover):
    """The bar widens under the pointer, then disappears as the new window takes the lower half."""
    x, y, w, h = BAR
    shown(tl, "hotbar", hover, BAR_DROP, .1, .15)
    tl.track("nzbar", [(hover, opacity(1)), (hover + .1, opacity(0)), (OPENING, opacity(0)),
                       (OPENING + .001, opacity(1))])

    # Crop the photo grid as its window gets shorter so the thumbnails stay square.
    crop = rect(*LEFT, 8, **{"class": "split"})
    whole, halved = "transform:scaleY(1)", f"transform:scaleY({top_half(LEFT)[3] / LEFT[3]:.4f})"
    tl.track("split", [(BAR_DROP, whole, EIO), (BAR_DROP + .45, halved), (OPENING, halved),
                       (OPENING + .001, whole)], origin=(0, LEFT[1]))
    arriving(tl, "blue", ADDED, center(BAR), BAR_DROP + .15, OPENING, .001)
    return [
        f'<clipPath id="photos">{crop}</clipPath>',
        f'<g clip-path="url(#photos)">{arriving_window("pink", LEFT, "pink")}</g>',
        arriving_window("blue", ADDED, "blue"),
        new_zone_bar("left", "nzbar"),
        '<g class="hotbar">' + rect(x, y, 2 * w, h, w, fill=ZBLUE, fill_opacity=".45", stroke=ZBLUE) + "</g>",
    ]


def build(path):
    tl = Timeline(DUR, T_STILL)
    pointer = Pointer(tl, REST)
    pointer.move(.4, 1.05, icon_center(S, "green"))
    pointer.press(ICON_DRAG[0] - .25)  # hold briefly so the icon under the pointer is easy to see
    pointer.move(*ICON_DRAG, center(RIGHT))
    pointer.release(ICON_DROP)

    pointer.move(3.95, 4.65, DOCK_ICON)
    pointer.move(5.25, 5.7, DM_ROW2)
    pointer.press(MENU_DRAG[0] - .06)
    pointer.move(*MENU_DRAG, center(LEFT))
    pointer.release(MENU_DROP)

    pointer.move(10.15, 10.85, icon_center(S, "blue"))
    pointer.press(BAR_DRAG[0] - .25)
    pointer.move(*BAR_DRAG, center(BAR))
    pointer.release(BAR_DROP)
    pointer.jump(OPENING, REST)
    pointer.tracks()
    menu = dock_menu(tl, 4.8, 5.6, MENU_DRAG[0] + .08)

    # Each drag carries a preview. Only the zone or bar under the pointer lights up.
    def during(cls, *spans):
        tl.track(cls, [point for start, end in spans for point in (
            (start, opacity(0)), (start + .08, opacity(1)), (end, opacity(1)), (end + .12, opacity(0)))])

    hover = pointer.crossing(BAR_DRAG, BAR)
    for cls in ("pill", "ov"):
        during(cls, (ICON_DRAG[0] + .08, ICON_DROP), (MENU_DRAG[0] + .08, MENU_DROP),
               (BAR_DRAG[0] + .08, BAR_DROP))
    during("hot1", (pointer.crossing(ICON_DRAG, RIGHT), ICON_DROP),
           (MENU_DRAG[0] + .08, pointer.crossing(MENU_DRAG, RIGHT, leaving=True)))
    during("hot0", (pointer.crossing(MENU_DRAG, LEFT), MENU_DROP), (pointer.crossing(BAR_DRAG, LEFT), hover))

    # Each original window fades as its replacement grows into the zone.
    for cls, drop in (("orange", ICON_DROP), ("purple", MENU_DROP)):
        tl.track(cls, [(drop, opacity(1)), (drop + .35, opacity(0)), (OPENING, opacity(0)),
                       (OPENING + .001, opacity(1))])
    arriving(tl, "green", RIGHT, center(RIGHT), ICON_DROP, OPENING, .001)
    arriving(tl, "pink", LEFT, center(LEFT), MENU_DROP, OPENING, .001)

    bar_x, bar_y = center(BAR)
    shown(tl, "barname", BAR_DRAG[0] - .6, BAR_DROP, .2, .15)
    content = [
        f'<g class="purple">{window(LEFT, "purple")}</g>',
        f'<g class="orange">{window(RIGHT, "orange")}</g>',
        new_zone_bar("right"), arriving_window("green", RIGHT, "green"),
        *add_zone(tl, hover),
        menu, overlays((LEFT, RIGHT)),
        label("barname", "New Zone Bar", (bar_x + 150, bar_y - 100), (bar_x, bar_y - 50)),
        pointer.svg(drag_pill(72)),
    ]
    write_scene(path, TITLE, "scripts/tour-dock-drag-animation.py", tl, content, CAPTIONS, restart_at=RESTART)


if __name__ == "__main__":
    build(sys.argv[1])
