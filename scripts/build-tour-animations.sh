#!/bin/bash

# Regenerates the scenes of the tour's chapters, the SVG animations in Resources/Tour that build.sh
# bundles, and its still picture, then the tour's web page from them (see build-web-tour.py).
# Usage: ./scripts/build-tour-animations.sh

set -e

cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p Resources/Tour

python3 scripts/activefit-winshot-animation.py Resources/Tour/winshot-switching.svg --tour
for scene in zones destination finding moving replace modifier-drag keyboard-zones keyboard-one-zone keyboard-clear \
             keyboard-stepping keyboard-acting winshot-display; do
    python3 "scripts/tour-$scene-animation.py" "Resources/Tour/$scene.svg"
done
python3 scripts/tour-zonogy-menu-image.py Resources/Tour/zonogy-menu.svg
python3 scripts/build-web-tour.py
