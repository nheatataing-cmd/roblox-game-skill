#!/usr/bin/env bash
# Runs every offline check:
#   1. type check + Luau lints of all code against the Roblox API (luau-lsp)
#   2. Selene lints (skipped if selene isn't installed)
#   3. cross-service calls on the server (tools/check-services.py)
#   4. string contracts between server and client (tools/check-wiring.py)
#   5. unit tests of the shared game logic (tests/run.luau, skipped without Lune)
#   6. headless playtest: the real server and client code in a fake engine,
#      one solo match and the respawn scenario (tests/sim, needs Lune;
#      SIM=0 skips it, SIM_SECONDS sets the solo run's length)
#
# Needs: rojo and luau-lsp on PATH (or ROJO / LUAU_LSP env vars), the Roblox
# definitions file from the luau-lsp repo (scripts/globalTypes.None.d.luau) in
# ROBLOX_DEFS, and python3. Optional: selene (SELENE) and lune (LUNE).
set -euo pipefail
cd "$(dirname "$0")/.."

ROJO="${ROJO:-rojo}"
LUAU_LSP="${LUAU_LSP:-luau-lsp}"
LUNE="${LUNE:-lune}"
SELENE="${SELENE:-selene}"
ROBLOX_DEFS="${ROBLOX_DEFS:-globalTypes.None.d.luau}"
OUT_DIR="${OUT_DIR:-build}"

echo "== types and lints"
mkdir -p "$OUT_DIR"
"$ROJO" sourcemap default.project.json -o "$OUT_DIR/sourcemap.json"
"$LUAU_LSP" analyze \
	--definitions=@roblox="$ROBLOX_DEFS" \
	--sourcemap="$OUT_DIR/sourcemap.json" \
	--base-luaurc=.luaurc \
	src

echo "== selene"
if command -v "$SELENE" > /dev/null; then
	"$SELENE" --display-style quiet src tests tools/loader.luau tools/bake-map.luau
else
	echo "skipped: selene not found"
fi

echo "== server cross-service calls"
python3 tools/check-services.py

echo "== server/client wiring"
python3 tools/check-wiring.py

echo "== unit tests"
if command -v "$LUNE" > /dev/null; then
	"$LUNE" run tests/run.luau
else
	echo "skipped: lune not found"
fi

echo "== headless playtest"
if [ "${SIM:-1}" = "0" ]; then
	echo "skipped: SIM=0"
elif command -v "$LUNE" > /dev/null; then
	"$ROJO" build default.project.json -o "$OUT_DIR/sim.rbxl"
	SIM_ARGS=(--sourcemap "$OUT_DIR/sourcemap.json")
	if [ -f "$ROBLOX_DEFS" ]; then
		SIM_ARGS+=(--defs "$ROBLOX_DEFS")
	fi
	"$LUNE" run tests/sim/run.luau "$OUT_DIR/sim.rbxl" "${SIM_ARGS[@]}" --seconds "${SIM_SECONDS:-200}" --seed 1
	"$LUNE" run tests/sim/run.luau "$OUT_DIR/sim.rbxl" "${SIM_ARGS[@]}" --seconds 200 --seed 2 --scenario respawn
else
	echo "skipped: lune not found"
fi
