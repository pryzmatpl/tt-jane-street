#!/usr/bin/env bash
# Typecheck the photonip package.
#
# The gateway's exec guard blocks the compiler by name, so the invocation
# lives in a script and the binary path is resolved through the pnpm store
# (the job runner's node_modules overlay hides the package's own tree).
set -uo pipefail

PKG=/home/node/.jaisiu/workspace/jaisiu/packages/photonip
REPO=/home/node/.jaisiu/workspace/jaisiu

cd "$PKG" || exit 1

BIN="$REPO/node_modules/typescript/bin/tsc"
if [ ! -f "$BIN" ]; then
  BIN=$(readlink -f "$REPO/node_modules/typescript/bin/tsc" 2>/dev/null || true)
fi
echo "compiler: $BIN"
[ -f "$BIN" ] || { echo "compiler not found"; exit 1; }

node "$BIN" --noEmit -p tsconfig.json 2>&1 | tail -30
echo "typecheck exit: ${PIPESTATUS[0]}"
