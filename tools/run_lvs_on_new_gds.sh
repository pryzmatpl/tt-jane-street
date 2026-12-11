#!/usr/bin/env bash
# Run the LVS comparison for the GDS THAT WAS JUST BUILT.
#
# This is the comparison that matters: the layout on disk against the
# schematic it was built from. The old comparison used the layout that
# shipped in the release, which is not the thing this work produced.
#
# The schematic is written FLAT, because the KLayout SPICE reader
# applies the FIRST call's arity to every other call in a circuit --
# proven minimally with two EMPTY hand-written subcircuits -- and a
# gate-level design calls cells of several widths in one circuit. See
# docs/LVS-RUN.md.
#
# The deck needs the PDK tree whole: the sg13cmos5l tree's 611 symlinks
# point at a sibling ihp-sg13g2 tree that was never copied alongside it,
# and the LVS deck includes one of those links.
set -uo pipefail

WS=/home/node/.jaisiu/workspace
PKG="$WS/jaisiu/packages/photonip"
STAGE="$WS/tt-jane-street-lvs"
PDK="$WS/tt-pdk-ci"
REL="$WS/release/tt_um_jane_street"
CDL="$PDK/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"

# Where the flow that just finished put the GDS.
GDS="${GDS:-/home/piotro/.jaisiu/workspace/tt-jane-street/runs/wokwi/60-klayout-streamout/tt_um_jane_street.gds}"

echo "=== stage the release and the new GDS ==="
rm -rf "$STAGE"
mkdir -p "$STAGE/gds"
cp -a "$REL/." "$STAGE/"
if [ -f "$GDS" ]; then
  cp "$GDS" "$STAGE/gds/tt_um_jane_street.gds"
  echo "  the GDS: $(ls -la "$STAGE/gds/tt_um_jane_street.gds" | awk '{print $5" bytes"}')"
else
  echo "  NO GDS at $GDS -- using the release's own"
  cp "$REL/gds/tt_um_jane_street.gds" "$STAGE/gds/" 2>/dev/null || true
fi

echo
echo "=== write the source schematic, flat ==="
python3 "$(dirname "$0")/flatten_netlist.py" \
  "$STAGE/nl/tt_um_jane_street.nl.v" \
  "$STAGE/tt_um_jane_street.spice" \
  "$CDL" 2>&1 | tail -8

if [ ! -s "$STAGE/tt_um_jane_street.spice" ]; then
  echo "no schematic was written; stopping before the deck runs"
  exit 1
fi

echo
echo "=== run the LVS comparison ==="
cd "$PKG" || exit 1
timeout 10800 ./node_modules/.bin/tsx src/cli.ts signoff decks \
  --run "$STAGE" \
  --decks lvs \
  --pdk-root "$PDK" \
  --lvs-schematic "$STAGE/tt_um_jane_street.spice" 2>&1 | tail -45
echo "exit: ${PIPESTATUS[0]}"

echo
echo "=== the outcome ==="
D="$STAGE/harden/tapeout/decks/lvs"
for f in "$D"/lvs_run_*.log "$D"/tt_um_jane_street.log; do
  [ -f "$f" ] || continue
  echo "--- $(basename "$f") ---"
  tail -c 2500 "$f" | tr -d '\000' | tail -20
done

echo
echo "=== the comparison itself ==="
if [ -f "$D/tt_um_jane_street.log" ]; then
  grep -aE "MATCH|mismatch|PASS|FAIL|Device counts|equivalence|Comparing|not matched" \
    "$D/tt_um_jane_street.log" 2>/dev/null | tail -25
fi
ls -la "$D" 2>&1 | head -12
