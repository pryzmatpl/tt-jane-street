#!/usr/bin/env bash
# Run the LVS comparison for the Jane Street release.
#
# The deck is the PDK's OWN: `libs.tech/klayout/tech/lvs/sg13cmos5l.lvs`, run
# through the PDK's OWN runner `run_lvs.py`, which is what sets the deck's
# `$schematic` variable. PhotonIP ships no runner for this PDK on purpose.
#
# The comparison answers one question: does the layout in the GDS, extracted
# back into a netlist, match the schematic the design was compiled from?
#
# A pass here is a real result. A failure is also a real result. What must
# NOT happen is the deck appearing to run without checking anything, so the
# runner's own exit status and report are both captured.
set -uo pipefail

WS=/home/node/.jaisiu/workspace
PKG="$WS/jaisiu/packages/photonip"
REL="$WS/release/tt_um_jane_street"
STAGE="$WS/tt-jane-street-lvs"
PDK="$WS/tt-pdk-ci"

echo "=== stage the release ==="
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -a "$REL/." "$STAGE/"

echo
echo "=== run the LVS deck ==="
cd "$PKG" || exit 1
timeout 3000 ./node_modules/.bin/tsx src/cli.ts signoff decks \
  --run "$STAGE" \
  --decks lvs \
  --pdk-root "$PDK" 2>&1 | tail -40
echo "exit: ${PIPESTATUS[0]}"

echo
echo "=== the evidence ==="
find "$STAGE/harden/tapeout/decks/lvs" -type f -printf '%10s %p\n' 2>/dev/null | head -20

echo
echo "=== the report, if there is one ==="
for f in "$STAGE/harden/tapeout/decks/lvs/lvs.lyrdb" \
         "$STAGE/harden/tapeout/decks/lvs/lvs.log"; do
  if [ -f "$f" ]; then
    echo "--- $f ---"
    tail -c 4000 "$f" | tr -d '\000' | tail -35
  fi
done
