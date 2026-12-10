#!/usr/bin/env bash
# Renders the app icon (AppIconArt in MachOUI) to Assets/AppIcon.icns and Assets/AppIcon.png.
# package_app.sh copies the .icns into MachAtlas.app.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product MachAtlas
BIN="$(swift build --show-bin-path)/MachAtlas"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
"$BIN" --export-icon "$WORK/AppIcon.iconset"
mkdir -p Assets
iconutil -c icns "$WORK/AppIcon.iconset" -o Assets/AppIcon.icns
cp "$WORK/AppIcon.iconset/icon_512x512@2x.png" Assets/AppIcon.png
echo "Wrote Assets/AppIcon.icns and Assets/AppIcon.png"
