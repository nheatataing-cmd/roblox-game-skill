#!/usr/bin/env bash
# Type-checks the whole project against the Roblox API with luau-lsp.
#
# Needs: rojo and luau-lsp on PATH (or ROJO / LUAU_LSP env vars), plus the
# Roblox definitions file from the luau-lsp repo
# (scripts/globalTypes.None.d.luau) in ROBLOX_DEFS.
set -euo pipefail
cd "$(dirname "$0")/.."

ROJO="${ROJO:-rojo}"
LUAU_LSP="${LUAU_LSP:-luau-lsp}"
ROBLOX_DEFS="${ROBLOX_DEFS:-globalTypes.None.d.luau}"
OUT_DIR="${OUT_DIR:-build}"

mkdir -p "$OUT_DIR"
"$ROJO" sourcemap default.project.json -o "$OUT_DIR/sourcemap.json"
"$LUAU_LSP" analyze \
	--definitions=@roblox="$ROBLOX_DEFS" \
	--sourcemap="$OUT_DIR/sourcemap.json" \
	--base-luaurc=.luaurc \
	src
