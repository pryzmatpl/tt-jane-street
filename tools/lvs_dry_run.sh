#!/usr/bin/env bash
# Dry-run the LVS deck for the Jane Street release.
#
# The deck builder needs a run directory it recognises: a GDS, a schematic
# netlist to compare against, and a PDK root. The Jane Street release is laid
# out as a flow release, not as a photonip run, so this stages it into the
# shape the deck builder expects and asks it what it would do BEFORE running
# anything.
#
# --dry-run makes the builder print its plan instead of invoking KLayout.
set -uo pipefail

WS=/home/node/.jaisiu/workspace
PKG="$WS/jaisiu/packages/photonip"
REL="$WS/release/tt_um_jane_street"
STAGE="$WS/tt-jane-street-lvs"
PDK="$WS/tt-pdk-ci"

echo "=== stage the release into the shape the deck builder reads ==="
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -a "$REL/." "$STAGE/"

# The builder looks for a routed die under gds/ or at the root.
ls -la "$STAGE/gds/" 2>&1 | head -5
ls -la "$STAGE/nl/" 2>&1 | head -5

echo
echo "=== the dry run ==="
cd "$PKG" || exit 1
timeout 600 ./node_modules/.bin/tsx src/cli.ts signoff decks \
  --run "$STAGE" \
  --decks lvs \
  --pdk-root "$PDK" \
  --dry-run 2>&1 | tail -40
echo "exit: ${PIPESTATUS[0]}"
