#!/usr/bin/env bash
# Run the congestion-predictor gate test for the GPU router.
#
# The gateway's job runner mounts a filtered overlay of node_modules: the
# package's own node_modules/vitest/vitest.mjs is absent there, so vitest
# cannot be started from inside a bounded job. The host has the full tree.
#
# What this verifies: that the DESIGNED weights (not learned ones) still
# separate the measured Jane Street runs -- the closed ones from the jammed
# ones. That separation is the whole justification for the GPU planner, so
# the test has to pass before the planner is worth anything.
set -uo pipefail

PKG=/home/node/.jaisiu/workspace/jaisiu/packages/photonip
REPO=/home/node/.jaisiu/workspace/jaisiu

cd "$PKG" || exit 1

echo "=== which vitest ==="
for V in "$PKG/node_modules/vitest/vitest.mjs" "$REPO/node_modules/vitest/vitest.mjs"; do
  [ -f "$V" ] && echo "  $V"
done

echo
echo "=== the gate test ==="
node node_modules/vitest/vitest.mjs run tests/congestion-predictor.test.ts 2>&1 | tail -30
echo "exit: ${PIPESTATUS[0]}"
