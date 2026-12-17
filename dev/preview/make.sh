#!/usr/bin/env bash
# Makes preview.gif (Workshop) and poster.png (in-game mod list) with Zomboid Workshop Manager's GIF maker code:
# a player swaying to the game's red radio, music notes rising from it, "The Radio" on top.
# Needs the game, Blender and the Zomboid Workshop Manager source (~/zomboid-workshop-manager).
# The radio model and texture are the game's: they are converted into a temporary folder and never kept here.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/../.."
APP="${ZWM:-$HOME/zomboid-workshop-manager}/Sources"
MEDIA="$HOME/Library/Application Support/Steam/steamapps/common/ProjectZomboid/Project Zomboid.app/Contents/Java/media"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
cp "$MEDIA/textures/WorldItems/RadioRed.png" "$W/RadioRed.png"
/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup -P "$HERE/fbx2obj.py" -- \
    "$MEDIA/models_X/WorldItems/Radio.fbx" "$W/RadioRed.png" "$W/radio.obj" >/dev/null
swiftc -O -o "$W/render" "$HERE/main.swift" "$HERE/span.swift" "$APP/GifStage.swift" "$APP/GameAssets.swift" "$APP/XModel.swift" \
    "$APP/Backdrop.swift" "$APP/TilePacks.swift" "$APP/MediaFit.swift"
cd "$W"
OUTFIT=Camper ./render "$ROOT/preview.gif" gif
OUTFIT=Camper ./render poster.png poster
for d in "$ROOT"/Contents/mods/TheRadio/*/; do [ -f "$d/mod.info" ] && cp poster.png "$d/poster.png"; done
