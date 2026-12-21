#!/usr/bin/env python3
"""Generates Resources/Tour/modifier-drag.svg, the scene on the Mouse chapter's page about dragging with the
modifier keys.

One loop: three windows fill the display's three zones. With the modifier keys held (the cap under the display
lights up), the top-right window is grabbed by its middle, not its title bar, and dragged as if by it: every zone
gets an overlay, and the one under the pointer lights up. Mid-drag the keys are released, then tapped: the
window floats, shrinking around the point grabbed to its floating size, and its zone is left empty, with a
placeholder, which becomes the destination on the drop. Then the floating window is grabbed the same way and
dragged over the bottom-right window, and releasing and tapping the keys brings back the overlays: on the
drop it takes that zone, whose window is minimized. Finally the whole picture fades out and back in on the
opening arrangement, so the loop restarts where it began.

Usage: python3 scripts/tour-modifier-drag-animation.py Resources/Tour/modifier-drag.svg
"""
import sys

from animation_common import EIO, EOUT, ZBLUE, Timeline, at, center, opacity, overlays, placeholder, rect, scale
from tour_common import (LEFT, RESTART_COVER, RIGHT, TAP, Pointer, bottom_half, destination_indicator, hidden,
                         new_zone_bar, shown, top_half, window, write_scene)

DUR = 11.2  # loop length, seconds, before PAUSES lengthens its still stretches
T_STILL = 5.25  # frame shown where CSS animations don't run: the window floating, its zone the destination
TITLE = (
    "Dragging with the modifier keys in Zonogy. While the modifier keys are held, a window can be dragged by any "
    "part, as if by its title bar. Releasing them and tapping them mid-drag floats a tiled window, and its "
    "zone is left empty. A floating window dragged the same way can be dropped onto a full zone, whose window is "
    "minimized."
)
CAPTIONS = (  # (text, shown from, fading out at)
    ("Hold the modifier keys and drag a window by any part", .3, 2.6),
    ("Release them, then tap them: the window floats", 2.85, 5.45),
    ("Do the same with a floating window to drop it onto a full zone", 5.75, 9.9),
)
KEYS = (("{gesture keys}", 80, "kgest"),)

TOP, BOTTOM = top_half(RIGHT), bottom_half(RIGHT)
ZONES = (LEFT, TOP, BOTTOM)  # their overlays' highlights are hot0, hot1 and hot2
GRAB = center(TOP)  # the top-right window's middle, where it is grabbed
FLOAT_W, FLOAT_H = 290, 180  # the size it floats at
TURN = (330, 250)  # over the left window: where the first drag floats it
LANDED = (250, 330)  # where it floats after that drag, its center, still over the left window
OVER = (660, 360)  # over the bottom-right window, where the second drag drops it; never over the emptied zone
FLOAT = (TURN[0] - FLOAT_W / 2, TURN[1] - FLOAT_H / 2, FLOAT_W, FLOAT_H)  # the floating window, as it floats
SHRINK = FLOAT_W / TOP[2]  # from a zone's width to the floating width

# Each drag: the keys held to grab, the mouse down, the move, the keys released and then tapped (the tap
# switches the drag as they come up), then the drop.
KEYS_A, PRESS_A, MOVE_A, MOVE_A2, DROP_A = ((1.35, 2.8), (3.2, 3.2 + TAP)), 1.6, (1.7, 2.55), (3.95, 4.5), 4.65
KEYS_B, PRESS_B, MOVE_B, DROP_B = ((5.9, 7.35), (7.75, 7.75 + TAP)), 6.15, (6.25, 7.1), 8.45
FLOATED = KEYS_A[1][1] + .06  # the tap ends, and the window floats
PROMOTED = KEYS_B[1][1] + .06  # the tap ends, and the overlays return
RESTART = 10.2  # the picture is covered from here, and returns to its opening arrangement (see write_scene)
OPENING = RESTART + RESTART_COVER / 2  # when it does, unseen
REST = (LEFT[0] + 250, LEFT[1] + 320)  # pointer rest point


def inside(z, p):
    return z[0] <= p[0] <= z[0] + z[2] and z[1] <= p[1] <= z[1] + z[3]


def first(pointer, span, test):
    """The first moment of `span` when the pointer's position passes `test`."""
    start, end = span
    return next(t / 500 for t in range(int(start * 500), int(end * 500) + 1) if test(pointer.at(t / 500)))


def moved(offset):
    return at(offset[0], offset[1])


def build(path):
    tl = Timeline(DUR, T_STILL)
    tl.key_presses("kgest", [*KEYS_A, *KEYS_B])
    pointer = Pointer(tl, REST)
    pointer.move(.5, 1.2, GRAB)
    pointer.press(PRESS_A)
    pointer.move(*MOVE_A, TURN)
    pointer.move(*MOVE_A2, LANDED)
    pointer.release(DROP_A)
    pointer.press(PRESS_B)
    pointer.move(*MOVE_B, OVER)
    pointer.release(DROP_B)
    pointer.jump(OPENING, REST)
    pointer.tracks()

    # The first drag carries the tiled window, centered on the pointer. Floated, it shrinks around that point to
    # its floating size (one drawing fades into the other), and the zone it left shows a placeholder, which on
    # the drop becomes the destination, with a flash.
    gone = lambda o, k: opacity(o, scale(k))
    tl.track("btmv", [(MOVE_A[0], moved((0, 0)), EIO), (MOVE_A[1], moved((TURN[0] - GRAB[0], TURN[1] - GRAB[1]))),
                      (OPENING, moved((TURN[0] - GRAB[0], TURN[1] - GRAB[1]))), (OPENING + .001, moved((0, 0)))])
    tl.track("btfd", [(FLOATED, gone(1, 1), EOUT), (FLOATED + .3, gone(0, SHRINK)), (OPENING, gone(0, SHRINK)),
                      (OPENING + .001, gone(1, 1))], origin=GRAB)
    landed, over = (LANDED[0] - TURN[0], LANDED[1] - TURN[1]), (OVER[0] - TURN[0], OVER[1] - TURN[1])
    tl.track("bfmv", [(MOVE_A2[0], moved((0, 0)), EIO), (MOVE_A2[1], moved(landed)), (MOVE_B[0], moved(landed), EIO),
                      (MOVE_B[1], moved(over)), (OPENING, moved(over)), (OPENING + .001, moved((0, 0)))])
    tl.track("bffd", [(FLOATED, gone(0, 1 / SHRINK), EOUT), (FLOATED + .3, gone(1, 1)), (DROP_B, gone(1, 1), EOUT),
                      (DROP_B + .3, gone(0, 1 / SHRINK)), (OPENING, gone(0, 1 / SHRINK))], origin=TURN)
    tl.track("ph", [(FLOATED, opacity(0)), (FLOATED + .25, opacity(1)), (OPENING, opacity(1)),
                    (OPENING + .001, opacity(0))])
    tl.track("tgt", [(DROP_A + .05, opacity(0)), (DROP_A + .25, opacity(1)), (OPENING, opacity(1)),
                     (OPENING + .001, opacity(0))])
    tl.track("flash", [(DROP_A + .05, opacity(0)), (DROP_A + .15, opacity(1)), (DROP_A + .5, opacity(0))])

    # The second drag carries the floating window over the bottom-right one. Promoted, the drag shows the zone
    # overlays again; on the drop the window grows into that zone, and the window there is minimized.
    tl.track("bbfd", [(DROP_B, gone(0, SHRINK), EOUT), (DROP_B + .3, gone(1, 1)), (OPENING, gone(1, 1)),
                      (OPENING + .001, gone(0, SHRINK))], origin=OVER)
    hidden(tl, "orange", DROP_B + .1, OPENING, .3)

    # Drag feedback while the drag is a tiled one: a faint overlay on every zone, and a brighter one on the zone
    # under the pointer. A floating window's drag has none.
    tl.track("ov", [(PRESS_A - .05, opacity(0)), (PRESS_A + .1, opacity(1)), (FLOATED, opacity(1)),
                    (FLOATED + .15, opacity(0)), (PROMOTED, opacity(0)), (PROMOTED + .15, opacity(1)),
                    (DROP_B, opacity(1)), (DROP_B + .2, opacity(0))])
    shown(tl, "hot1", PRESS_A - .05, first(pointer, MOVE_A, lambda p: not inside(TOP, p)), .08, .08)
    shown(tl, "hot0", first(pointer, MOVE_A, lambda p: inside(LEFT, p)), FLOATED, .08, .15)
    shown(tl, "hot2", PROMOTED, DROP_B, .12, .2)

    x, y, w, h = TOP
    content = [
        window(LEFT, "purple"),
        f'<g class="orange">\n{window(BOTTOM, "orange")}\n</g>',
        placeholder("ph", TOP, "tgt"), f'<g class="tgt">{destination_indicator(TOP)}</g>',
        '<g class="flash">' + rect(x, y, w, h, 8, fill=ZBLUE, fill_opacity=".3", stroke=ZBLUE, stroke_width="4") + "</g>",
        new_zone_bar("left"),
        overlays(ZONES),
        f'<g class="bbfd">\n{window(BOTTOM, "blue")}\n</g>',
        f'<g class="btmv"><g class="btfd">\n{window(TOP, "blue")}\n</g></g>',
        f'<g class="bfmv"><g class="bffd" filter="url(#shadow)">\n{window(FLOAT, "blue")}\n</g></g>',
        pointer.svg(),
    ]
    write_scene(path, TITLE, "scripts/tour-modifier-drag-animation.py", tl, content, CAPTIONS, restart_at=RESTART,
                keys=KEYS)


if __name__ == "__main__":
    build(sys.argv[1])
