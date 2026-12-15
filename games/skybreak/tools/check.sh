#!/usr/bin/env bash
# Runs every offline check:
#   1. type check + Luau lints of all code against the Roblox API (luau-lsp)
#   2. cross-service calls on the server (tools/check-services.py)
#   3. string contracts between server and client (tools/check-wiring.py)
#   4. unit tests of the shared game logic (tests/run.luau, needs Lune)
#
# Needs: rojo and luau-lsp on PATH (or ROJO / LUAU_LSP env vars), the Roblox
# definitions file from the luau-lsp repo (scripts/globalTypes.None.d.luau) in
# ROBLOX_DEFS, python3, and lune (or LUNE) for the tests.
set -euo pipefail
cd "$(dirname "$0")/.."

ROJO="${ROJO:-rojo}"
LUAU_LSP="${LUAU_LSP:-luau-lsp}"
LUNE="${LUNE:-lune}"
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

echo "== server cross-service calls"
python3 tools/check-services.py

echo "== server/client wiring"
python3 tools/check-wiring.py

echo "== unit tests"
"$LUNE" run tests/run.luau
