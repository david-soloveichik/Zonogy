#!/usr/bin/env python3
"""Generates docs/images/experimental-floating.svg, the picture of "Keep floating zone windows always on top" on the
Experimental Features page (docs/experimental-features.md).

One loop, with the option on: a floating zone window overlaps two tiled windows. It has the focus (its traffic
lights are in color), and a few words are typed into it. Then a click focuses the left window, and typing goes on
there, while the floating zone window stays on top. Last, the left window is minimized, at once as with the
page's other feature on, and the Launcher opens in its zone, over the floating zone window too. Finally the whole
picture fades out and back in on the opening arrangement.

Usage: python3 scripts/experimental-floating-animation.py docs/images/experimental-floating.svg
"""
import re
import sys

from animation_common import (ZBLUE, Timeline, at, editor_lines, launcher, notes, placeholder, rect,
                              window_parts)
from tour_common import (CONTENT_OPACITY, LEFT, RESTART_COVER, RIGHT, Pointer, destination_indicator, hidden,
                         inactive_lights, new_zone_bar, panel, shown, window, write_scene)

DUR = 12.0  # loop length, seconds, before PAUSES lengthens its still stretches
T_STILL = 7.95  # frame shown where CSS animations don't run: the left window typed in, under the floating zone window
TITLE = (
    "Keeping floating zone windows on top in Zonogy. A floating zone window overlaps two tiled windows. It stays on "
    "top when you click a tiled window and type in it. When you minimize that window, the Launcher opens on top of "
    "everything."
)
CAPTIONS = (  # (text, shown from, fading out at)
    ("The floating zone window is active", .3, 2.9),
    ("It stays on top when you click a tiled window and type in it", 3.2, 8.0),
    ("When you minimize the tiled window, the Launcher opens on top", 8.3, 11.0),
)

ROWS = (("slate", 96, 52), ("orange", 116, 62), ("blue", 86, 48), ("green", 104, 56))  # the Launcher's, latest used first
FLOAT = (270, 90, 440, 230)  # the floating zone window, high enough to leave room for the typing below it
FIRST, CLICK = .7, 3.9  # typing in the floating zone window starts, then the click on the left window
SECOND = CLICK + 1  # typing there starts
TYPED = 4  # lines typed there
SPEED = 200  # how much of a line is typed per second
MINIMIZE = 9.1  # the click on the left window's minimize button
RESTART = 11.3  # the picture is covered from here, and returns to its opening arrangement (see write_scene)
OPENING = RESTART + RESTART_COVER / 2  # when it does, unseen
REST = (FLOAT[0] + 300, FLOAT[1] + 100)  # pointer rest point, on the floating zone window
UNCOVERED = (LEFT[0] + 290, LEFT[1] + 350)  # in the left window, below the floating zone window and beside the typing


def typing(tl, name, lines, start):
    """Types `lines`, the last ones of a window's content, from `start` on: each word's bar grows behind a text
    cursor. Returns the words and the cursor."""
    words, cursor, t = [], [], start
    for line in lines:
        if cursor:
            cursor.append((t - .001, cursor[-1][1]))  # wait at the end of the line before
        for word in re.findall("<rect.*?/>", line):
            x, y, w = (float(re.search(f' {side}="(.+?)"', word)[1]) for side in ("x", "y", "width"))
            cls, end = f"{name}{len(words)}", t + w / SPEED
            empty, full = "transform:scaleX(0)", "transform:scaleX(1)"
            tl.track(cls, [(t, empty), (end, full), (OPENING, full), (OPENING + .001, empty)], origin=(x, y))
            words.append(f'<g class="{cls}">{word}</g>')
            cursor += [(t, at(x, y)), (end, at(x + w, y))]
            t = end + .06
        t += .2
    tl.track(name, [*cursor, (OPENING, cursor[-1][1]), (OPENING + .001, cursor[0][1])])
    return "\n".join(words), f'<g class="{name}">{rect(2, -3.5, 1.8, 13, .9, fill=ZBLUE)}</g>'


def typed_window(tl, name, z, app, content, lines, start):
    """A window whose `content` is there from the start and whose `lines` are typed. While it has the focus (class
    `{name}on`), it shows its text cursor and colored traffic lights."""
    body, band, lights, outline = window_parts(z, app)
    words, cursor = typing(tl, name, lines, start)
    return "\n".join([body, band, f'<g opacity="{CONTENT_OPACITY}">', *content, words, "</g>", inactive_lights("off", z),
                      f'<g class="{name}on">{lights}{cursor}</g>', outline])


def build(path):
    tl = Timeline(DUR, T_STILL)
    pointer = Pointer(tl, REST)
    pointer.move(CLICK - 1, CLICK - .2, UNCOVERED)
    pointer.press(CLICK)  # held for a moment, so that the click stands out
    pointer.release(CLICK + .25)
    pointer.move(MINIMIZE - 1, MINIMIZE - .2, (LEFT[0] + 26, LEFT[1] + 11))
    pointer.press(MINIMIZE)
    pointer.release(MINIMIZE + .2)
    pointer.jump(OPENING, REST)
    pointer.tracks()
    hidden(tl, "noteon", CLICK + .05, OPENING, .08)
    shown(tl, "codeon", CLICK + .05, OPENING, .08, .001)
    gone = MINIMIZE + .25
    hidden(tl, "left", gone, OPENING, .001)
    shown(tl, "empty", gone, OPENING, .001, .001)
    panel(tl, "lc", LEFT, gone + .05, OPENING)

    code, note = editor_lines(*LEFT), notes(*FLOAT)
    numbers = [line[:line.index("/>") + 2] for line in code[-TYPED:]]  # line numbers, there from the start
    content = [
        f'<g class="empty">\n{placeholder("ph", LEFT)}\n{destination_indicator(LEFT)}\n</g>',
        '<g class="left">', typed_window(tl, "code", LEFT, "slate", code[:-TYPED] + numbers,
                                         [line.removeprefix(number) for line, number in zip(code[-TYPED:], numbers)],
                                         SECOND), "</g>",
        window(RIGHT, "blue"), inactive_lights("off", RIGHT),
        new_zone_bar("left"), new_zone_bar("right"),
        f'<g filter="url(#shadow)">\n{typed_window(tl, "note", FLOAT, "orange", note[:-2], note[-2:], FIRST)}\n</g>',
        launcher("lc", LEFT, ROWS, running=("slate", "orange", "blue")),
        pointer.svg(),
    ]
    write_scene(path, TITLE, "scripts/experimental-floating-animation.py", tl, content, CAPTIONS, restart_at=RESTART)


if __name__ == "__main__":
    build(sys.argv[1])
