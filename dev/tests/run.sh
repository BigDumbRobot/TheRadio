#!/usr/bin/env bash
# usage: dev/tests/run.sh [Last Hope Radio mod folder]     needs lua and ffmpeg
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BASE="${1:-$HOME/Library/Application Support/Steam/steamapps/workshop/content/108600/3857731663/mods/LastHopeRadio}"
[ -d "$BASE/42" ] || { echo "Last Hope Radio not found: $BASE" >&2; exit 2; }
WORK="${WORK:-$(mktemp -d)}"
ln -sfn "$BASE" "$WORK/base"
ln -sfn "$HERE/../../Contents/mods/LastHopeRadioTrueMusic" "$WORK/addon"
enc=(-c:a vorbis -strict -2)
for s in "a 31.5 44100" "b 200.25 48000"; do
    set -- $s
    ffmpeg -v error -y -f lavfi -i "anoisesrc=r=$3:d=$2:a=0.1" -ac 2 "${enc[@]}" "$WORK/$1.ogg"
done
head -c 20000 /dev/zero > "$WORK/bad.ogg"
[ -n "${PREPARE_ONLY:-}" ] || lua "$HERE/station.lua" "$WORK"
