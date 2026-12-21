#!/usr/bin/env python3
"""Generates Resources/Tour/dock-drag.svg, the Mouse chapter's two ways to drag from the Dock.

Dragging the green app's icon fills the empty right zone. Hovering over the pink app's icon opens its
DockMenu. Its second window is dragged across the display to replace the window on the left.

Usage: python3 scripts/tour-dock-drag-animation.py Resources/Tour/dock-drag.svg
"""
import sys

from animation_common import Timeline, center, drag_pill, icon_center, opacity, overlays, placeholder
from tour_common import (DM_ROW2, DOCK_ICON, LEFT, RESTART_COVER, RIGHT, S, Pointer, arriving, arriving_window,
                         destination_indicator, dock_menu, new_zone_bar, shown, window, write_scene)

DUR = 11.2  # seconds, before PAUSES lengthens the still stretches
T_STILL = 6.0  # the menu's second window highlighted, for viewers without animation
TITLE = (
    "Dragging from the Dock in Zonogy. Drag a Dock icon to the empty zone on the right. The app's window "
    "fills that zone. Hover over another Dock icon and drag a minimized window from the menu to the zone on "
    "the left. Zonogy restores that window and minimizes the one it replaces."
)
CAPTIONS = (
    ("Drag a Dock icon to the empty zone", .3, 3.55),
    ("Hover over another Dock icon to see its windows", 3.8, 6.1),
    ("Drag a window from the menu to replace the one on the left", 6.35, 9.8),
)

REST = (LEFT[0] + 245, LEFT[1] + 270)
ICON_DRAG, ICON_DROP = (1.4, 2.5), 2.8
MENU_DRAG, MENU_DROP = (6.85, 8.1), 8.45
RESTART = 10.2
OPENING = RESTART + RESTART_COVER / 2  # reset the scene while covered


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
    pointer.jump(OPENING, REST)
    pointer.tracks()
    menu = dock_menu(tl, 4.8, 5.6, MENU_DRAG[0] + .08)

    # Both drags carry a window preview. The second drag passes over the right zone on its way left.
    def during(cls, *spans):
        tl.track(cls, [point for start, end in spans for point in (
            (start, opacity(0)), (start + .08, opacity(1)), (end, opacity(1)), (end + .12, opacity(0)))])

    for cls in ("pill", "ov"):
        during(cls, (ICON_DRAG[0] + .08, ICON_DROP), (MENU_DRAG[0] + .08, MENU_DROP))
    during("hot1", (pointer.crossing(ICON_DRAG, RIGHT), ICON_DROP),
           (MENU_DRAG[0] + .08, pointer.crossing(MENU_DRAG, RIGHT, leaving=True)))
    shown(tl, "hot0", pointer.crossing(MENU_DRAG, LEFT), MENU_DROP, .08, .12)

    # The placeholder on the right and the previous window on the left give way to the dropped windows.
    for cls, drop in (("empty", ICON_DROP), ("previous", MENU_DROP)):
        tl.track(cls, [(drop, opacity(1)), (drop + .15, opacity(0)), (OPENING, opacity(0)),
                       (OPENING + .001, opacity(1))])
    arriving(tl, "green", RIGHT, center(RIGHT), ICON_DROP, OPENING, .001)
    arriving(tl, "pink", LEFT, center(LEFT), MENU_DROP, OPENING, .001)

    content = [
        f'<g class="previous">{window(LEFT, "purple")}</g>',
        f'<g class="empty">{placeholder("ph", RIGHT)}{destination_indicator(RIGHT)}</g>',
        new_zone_bar("left"), new_zone_bar("right"),
        arriving_window("green", RIGHT, "green"), arriving_window("pink", LEFT, "pink"),
        menu, overlays((LEFT, RIGHT)), pointer.svg(drag_pill(72)),
    ]
    write_scene(path, TITLE, "scripts/tour-dock-drag-animation.py", tl, content, CAPTIONS, restart_at=RESTART)


if __name__ == "__main__":
    build(sys.argv[1])
