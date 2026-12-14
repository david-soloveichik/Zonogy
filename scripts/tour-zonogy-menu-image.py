#!/usr/bin/env python3
"""Generates Resources/Tour/zonogy-menu.svg, the picture in the Zonogy menu part of the Welcome chapter's More to
discover page: Zonogy's icon in the menu bar, with its whole menu open below it, down to Quit Zonogy. Its opening
tag marks Inspect Frontmost Window and Help, in that order, for the arrows from the page's lines beside the picture
(see Sources/Tour/TourCalloutsView.swift).

A still picture in the style of the tour's scenes, drawn the size macOS draws it, a unit to a point. The tour shows
it smaller.

Usage: python3 scripts/tour-zonogy-menu-image.py Resources/Tour/zonogy-menu.svg
"""
import re
import sys
from pathlib import Path

from animation_common import FONT, bar, document, n, rect, wallpapers

MENU_X, MENU_W = 18, 232  # the menu's left edge, under the left edge of Zonogy's lit icon, and its width
MENU_BAR_H, ROW_H, SEPARATOR_H = 24, 22, 11
MENU_TOP = MENU_BAR_H + 4
S = (-1050, 0, 1500, 900)  # the display's screen, all around the picture, with its wallpaper's glow behind the menu
ICON = Path(__file__).resolve().parent.parent / "Resources/icon_menubar.svg"
TITLE = "The Zonogy menu, opened from Zonogy's icon in the menu bar."
ITEMS = (  # (title, keys) as the menu has them, the version line without the version, which changes; None for a
    # separator. The first is dimmed.
    ("Zonogy", ""),
    ("Check for Updates...", ""),
    ("Preferences...", "⌘,"),
    None,
    ("Inspect Frontmost Window...", ""),
    None,
    ("Clear All Snapshots", ""),
    ("Save Snapshot", ""),
    None,
    ("Help", "›"),
    None,
    ("Quit Zonogy", "⌘Q"),
)
MARKED = ("Inspect Frontmost Window...", "Help")  # the items the lines beside the picture point at, in their order


def tops():
    """Each item's top edge, separators included, and the menu's bottom edge."""
    y, out = MENU_TOP + 5, []
    for item in ITEMS:
        out.append((item, y))
        y += SEPARATOR_H if item is None else ROW_H
    return out, y + 5


ROWS, MENU_BOTTOM = tops()
W = MENU_X + MENU_W + 14
H = MENU_BOTTOM + 12  # room under the menu for its shadow


def text(x, y, string, color, opacity=1, anchor="start"):
    """A line of the menu's text, 13 points as macOS sets it, on the baseline y."""
    faded = f' fill-opacity="{n(opacity)}"' if opacity != 1 else ""
    return (f'<text x="{n(x)}" y="{n(y)}" text-anchor="{anchor}" font-family="{FONT}" font-size="13" '
            f'fill="{color}"{faded}>{string}</text>')


def zonogy_icon(x, y):
    """Zonogy's menu bar icon, its top left corner at (x, y), drawn white as macOS draws it in a dark menu bar."""
    shapes = re.search(r"<svg[^>]*>(.*)</svg>", ICON.read_text(), re.S)[1].strip()
    return f'<g transform="translate({n(x)} {n(y)}) scale(.5)" fill="#fff">{shapes}</g>'  # 44 units to 22 points


def menu_bar():
    """A stretch of the menu bar: other status items as bars, as in the scenes, and Zonogy's icon, lit as macOS
    lights an item whose menu is open."""
    icon_x = MENU_X + 6
    s = [rect(S[0], S[1], S[2], MENU_BAR_H, fill="#05070d", fill_opacity=".28"),
         bar(icon_x - 14 - 15, 8.5, 15, 7, "#fff", .55),  # cut by the picture's edge, as the menu bar runs on
         rect(MENU_X, 2, 34, MENU_BAR_H - 4, 6, fill="#fff", fill_opacity=".2"), zonogy_icon(icon_x, 1)]
    x = icon_x + 22 + 14
    for width in (15, 15, 21, 15, 15, 15, 74):  # to the clock, beyond the picture's edge
        s.append(bar(x, 8.5, width, 7, "#fff", .55))
        x += width + 14
    return "\n".join(s)


def menu():
    """Zonogy's menu."""
    rows = []
    for index, (item, y) in enumerate(ROWS):
        if item is None:
            rows.append(rect(MENU_X + 12, y + 5, MENU_W - 24, 1, fill="#fff", fill_opacity=".14"))
            continue
        title, keys = item
        rows.append(text(MENU_X + 20, y + 15, title, "#8d929c" if index == 0 else "#f2f4f8"))
        if keys:
            rows.append(text(MENU_X + MENU_W - 16, y + 15, keys, "#f2f4f8", .55, "end"))
    panel = rect(MENU_X, MENU_TOP, MENU_W, MENU_BOTTOM - MENU_TOP, 10, fill="#25272e", fill_opacity=".95",
                 stroke="#fff", stroke_opacity=".14", filter="url(#shadow)")
    return "\n".join([panel, *rows])


def marks():
    """Where the arrows end, as fractions of the picture's width and height: just before each marked item's title,
    level with its middle."""
    centers = {item[0]: y + ROW_H / 2 for item, y in ROWS if item}
    return " ".join(f"{(MENU_X + 14) / W:.4f},{centers[title] / H:.4f}" for title in MARKED)


def build(path):
    content = [wallpapers((S,)), menu_bar(), menu()]
    with open(path, "w") as f:
        f.write(document((W, H), TITLE, "scripts/tour-zonogy-menu-image.py", (S,), "", content, "", fluid=True,
                         attributes=f' data-marks="{marks()}"'))


if __name__ == "__main__":
    build(sys.argv[1])
