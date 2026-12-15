#!/bin/bash
# Render every figure SVG to PNG with headless Chrome (size read from the SVG).
cd "$(dirname "$0")"
for f in fig*.svg table*.svg; do
  w=$(grep -o 'width="[0-9]*"' "$f" | head -1 | tr -dc 0-9); h=$(grep -o 'height="[0-9]*"' "$f" | head -1 | tr -dc 0-9)
  google-chrome --headless --disable-gpu --hide-scrollbars --force-device-scale-factor=1 --window-size=$w,$h --screenshot="$PWD/${f%.svg}.png" "file://$PWD/$f" >/dev/null 2>&1
done
