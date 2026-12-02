#!/bin/bash
# Turns assets/icon.svg into Resources/AppIcon.icns.
# Needs Google Chrome for the render (it draws SVG exactly, with transparency).
# Usage: bash assets/make-icon.sh
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d)"
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --log-level=3 \
  --default-background-color=00000000 --hide-scrollbars --window-size=1024,1024 \
  --screenshot="$WORK/icon1024.png" "file://$PWD/assets/icon.svg" >/dev/null 2>&1
SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"
for s in 16 32 128 256 512; do
  sips -z "$s" "$s" "$WORK/icon1024.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z "$d" "$d" "$WORK/icon1024.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
echo "wrote Resources/AppIcon.icns"
