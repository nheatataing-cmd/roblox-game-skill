#!/usr/bin/env bash
# Builds the place file and bakes the map into it so the world shows up in
# Studio edit mode.
#
#   bash tools/build.sh                 # writes Skybreak.rbxl
#   bash tools/build.sh out/Test.rbxl   # somewhere else
#
# Needs rojo (or ROJO). lune (or LUNE) is optional: without it the map isn't
# baked and the server builds it when the game starts instead.
set -euo pipefail
cd "$(dirname "$0")/.."

ROJO="${ROJO:-rojo}"
LUNE="${LUNE:-lune}"
OUT="${1:-Skybreak.rbxl}"

mkdir -p "$(dirname "$OUT")"
"$ROJO" build default.project.json -o "$OUT"
if command -v "$LUNE" > /dev/null; then
	"$LUNE" run tools/bake-map.luau "$OUT"
else
	echo "lune not found: map not baked, the server will build it at runtime"
fi
