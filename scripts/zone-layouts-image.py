#!/usr/bin/env python3
"""Generates docs/images/zone-layouts.svg, the README's picture of zone layouts: two displays side by side, each
with a caption under it. The first has two tiling zones, and the empty one, showing a placeholder, is the
destination. The second has three tiling zones and a window in the floating zone above them.

A still picture in the style of the README's animations, without the menu bar and Dock, to keep it plain.

Usage: python3 scripts/zone-layouts-image.py docs/images/zone-layouts.svg
"""
import sys

from animation_common import FONT, FRAME, GAP, MARGIN, center, document, full_window, n, placeholder, wallpapers
from tour_common import W as SCENE_W, bottom_half, destination_indicator, floating_zone_bar, label, top_half

W, H = 1240, 470
SW, SH = 540, 338  # each display's screen
S1 = (30 + FRAME, 30 + FRAME, SW, SH)
S2 = (S1[0] + SW + 2 * FRAME + 44, S1[1], SW, SH)
CAPTION_Y = S1[1] + SH + FRAME + 50
CONTENT_OPACITY = .5  # window content stays subtle
K = W / SCENE_W  # the README shows the picture as wide as the tour's scenes: labels scaled by this read the same
TITLE = (
    "Zone layouts in Zonogy. On the left, a display with two tiling zones: the empty one shows a placeholder and "
    "is the destination, marked by a glow and the bar above it. On the right, a display with three tiling zones, "
    "and a window in the floating zone above them."
)


def columns(screen):
    """The display's two columns, each as one zone, filling it: no menu bar or Dock takes room."""
    x, y, w, h = screen
    cw = (w - 2 * MARGIN - GAP) / 2
    return (x + MARGIN, y + MARGIN, cw, h - 2 * MARGIN), (x + MARGIN + cw + GAP, y + MARGIN, cw, h - 2 * MARGIN)


def caption(text, screen):
    """`text` centered under the display, sized like the animations' captions."""
    return (f'<text x="{n(center(screen)[0])}" y="{n(CAPTION_Y)}" text-anchor="middle" font-family="{FONT}" '
            f'font-size="{n(W / 40)}" font-weight="500" fill="#e6eaf2">{text}</text>')


def build(path):
    empty, right1 = columns(S1)
    left2, right2 = columns(S2)
    tiles = (left2[0], left2[1], right2[0] + right2[2] - left2[0], left2[3])
    floating = (center(tiles)[0] - 145, center(tiles)[1] - 100, 290, 190)
    fx, fbottom = center(floating)[0], floating[1] + floating[3]

    content = [
        wallpapers((S1, S2)), floating_zone_bar(S1), floating_zone_bar(S2),
        placeholder("ph", empty), destination_indicator(empty),
        full_window(right1, "blue", CONTENT_OPACITY),
        full_window(left2, "purple", CONTENT_OPACITY),
        full_window(top_half(right2), "green", CONTENT_OPACITY),
        full_window(bottom_half(right2), "orange", CONTENT_OPACITY),
        # A floating window casts a shadow on the tiles under it.
        f'<g filter="url(#shadow)">\n{full_window(floating, "teal", CONTENT_OPACITY)}\n</g>',
        label("emptyname", "Empty zone\n(placeholder)", center(empty), k=K),
        label("floatname", "Floating zone", (fx, fbottom + 30), (fx, fbottom - 8), k=K),
    ]
    captions = caption("2 tiling zones", S1) + "\n" + caption("3 tiling zones + floating zone", S2)
    with open(path, "w") as f:
        f.write(document((W, H), TITLE, "scripts/zone-layouts-image.py", (S1, S2), "", content, captions))


if __name__ == "__main__":
    build(sys.argv[1])
