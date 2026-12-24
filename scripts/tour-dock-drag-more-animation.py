#!/usr/bin/env python3
"""Generates Resources/Tour/dock-drag-more.svg, the Mouse chapter's More ways to drag from the Dock scene.

It opens as the previous page's scene (scripts/tour-dock-drag-animation.py) ended, with a window added in the
floating zone. Dropping the blue app's Dock icon on a New Zone Bar opens its window below the photo window.
Dropping the amber app's icon on the floating zone window replaces it at the same size and position.

Usage: python3 scripts/tour-dock-drag-more-animation.py Resources/Tour/dock-drag-more.svg
"""
import sys

from animation_common import EIO, ZBLUE, Timeline, center, drag_pill, highlight, icon_center, opacity, overlay, rect
from tour_common import (LEFT, NEW_ZONE_BARS, RESTART_COVER, RIGHT, S, Pointer, arriving, arriving_window,
                         bottom_half, during, floating_zone_bar, label, new_zone_bar, shown, top_half, window,
                         write_scene)

DUR = 11.4  # seconds, before PAUSES lengthens the still stretches
T_STILL = 7.6  # the second icon over the floating zone window, for viewers without animation
TITLE = (
    "More ways to drag from the Dock in Zonogy. Drop a Dock icon on a New Zone Bar to open the app's window in a "
    "new zone below the existing one. Drop one on a floating zone window to replace it at the same size and "
    "position. Zonogy minimizes the previous window."
)
CAPTIONS = (
    ("Drop a Dock icon or window on a New Zone Bar", .3, 4.75),
    ("Or on a floating zone window to replace it at the same size and position", 5.0, 10.0),
)

REST = (LEFT[0] + 245, LEFT[1] + 270)
BAR_DRAG, BAR_DROP = (1.75, 2.95), 3.45
FLOAT_DRAG, FLOAT_DROP = (6.25, 7.35), 7.9
BAR = NEW_ZONE_BARS["left"]
UPPER, ADDED = top_half(LEFT), bottom_half(LEFT)  # the left zone once the new one is added below it
FLOAT = (RIGHT[0] + 92, RIGHT[1] + 44, 290, 190)  # clear of the new zone, whose window would minimize it
RESTART = 10.4
OPENING = RESTART + RESTART_COVER / 2  # reset the scene while covered


def add_zone(tl, hover):
    """The bar widens under the pointer, then disappears as the new window takes the lower half."""
    x, y, w, h = BAR
    shown(tl, "hotbar", hover, BAR_DROP, .1, .15)
    tl.track("nzbar", [(hover, opacity(1)), (hover + .1, opacity(0)), (OPENING, opacity(0)),
                       (OPENING + .001, opacity(1))])

    # Crop the photo grid as its window gets shorter so the thumbnails stay square.
    crop = rect(*LEFT, 8, **{"class": "split"})
    whole, halved = "transform:scaleY(1)", f"transform:scaleY({UPPER[3] / LEFT[3]:.4f})"
    tl.track("split", [(BAR_DROP, whole, EIO), (BAR_DROP + .45, halved), (OPENING, halved),
                       (OPENING + .001, whole)], origin=(0, LEFT[1]))
    arriving(tl, "blue", ADDED, center(BAR), BAR_DROP + .15, OPENING, .001)
    return [
        f'<clipPath id="photos">{crop}</clipPath>',
        f'<g clip-path="url(#photos)">{window(LEFT, "pink")}</g>',
        arriving_window("blue", ADDED, "blue"),
        new_zone_bar("left", "nzbar"),
        '<g class="hotbar">' + rect(x, y, 2 * w, h, w, fill=ZBLUE, fill_opacity=".45", stroke=ZBLUE) + "</g>",
    ]


def build(path):
    tl = Timeline(DUR, T_STILL)
    pointer = Pointer(tl, REST)
    pointer.move(.5, 1.2, icon_center(S, "blue"))
    pointer.press(BAR_DRAG[0] - .25)  # hold briefly so the icon under the pointer is easy to see
    pointer.move(*BAR_DRAG, center(BAR))
    pointer.release(BAR_DROP)

    pointer.move(5.05, 5.8, icon_center(S, "amber"))
    pointer.press(FLOAT_DRAG[0] - .25)
    pointer.move(*FLOAT_DRAG, center(FLOAT))
    pointer.release(FLOAT_DROP)
    pointer.jump(OPENING, REST)
    pointer.tracks()

    # Each drag carries a preview. Only the zone, bar or floating zone window under the pointer lights up, and
    # the Floating Zone Bar lights up with the window.
    on_bar, on_float = pointer.crossing(BAR_DRAG, BAR), pointer.crossing(FLOAT_DRAG, FLOAT)
    bar_drag, float_drag = (BAR_DRAG[0] + .08, BAR_DROP), (FLOAT_DRAG[0] + .08, FLOAT_DROP)
    during(tl, "pill", bar_drag, float_drag)
    during(tl, "ovbar", bar_drag)
    during(tl, "ovfloat", float_drag)
    during(tl, "hotleft", (pointer.crossing(BAR_DRAG, LEFT), on_bar))
    during(tl, "hotright", (pointer.crossing(FLOAT_DRAG, RIGHT), on_float))
    for cls in ("hotfloat", "hotfloatbar"):
        during(tl, cls, (on_float, FLOAT_DROP))

    # The floating zone window fades as its replacement grows into its frame.
    tl.track("teal", [(FLOAT_DROP, opacity(1)), (FLOAT_DROP + .35, opacity(0)), (OPENING, opacity(0)),
                      (OPENING + .001, opacity(1))])
    arriving(tl, "amber", FLOAT, center(FLOAT), FLOAT_DROP, OPENING, .001)

    bar_x, bar_y = center(BAR)
    shown(tl, "barname", BAR_DRAG[0] - .6, BAR_DROP, .2, .15)
    shown(tl, "floatname", FLOAT_DRAG[0] - .6, FLOAT_DROP, .2, .15)
    content = [
        window(RIGHT, "green"), new_zone_bar("right"),
        *add_zone(tl, on_bar),
        f'<g class="teal" filter="url(#shadow)">{window(FLOAT, "teal")}</g>',
        arriving_window("amber", FLOAT, "amber", floating=True),
        overlay("ovbar", (LEFT, RIGHT, FLOAT)), overlay("ovfloat", (UPPER, ADDED, RIGHT, FLOAT)),
        highlight("hotleft", LEFT), highlight("hotright", RIGHT), highlight("hotfloat", FLOAT),
        floating_zone_bar(lit="hotfloatbar"),
        label("barname", "New Zone Bar", (bar_x + 150, bar_y - 100), (bar_x, bar_y - 50)),
        label("floatname", "Floating zone window", (center(FLOAT)[0], FLOAT[1] + 42)),
        pointer.svg(drag_pill(72)),
    ]
    write_scene(path, TITLE, "scripts/tour-dock-drag-more-animation.py", tl, content, CAPTIONS, restart_at=RESTART)


if __name__ == "__main__":
    build(sys.argv[1])
