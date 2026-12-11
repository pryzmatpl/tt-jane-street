#!/usr/bin/env bash
# Run the LVS COMPARISON for the Jane Street release.
#
# The deck compares two netlists: the one it extracts from the layout, and
# the one the layout was made FROM. The schematic is written from the
# release's own gate-level Verilog netlist, in SPICE, with the pin order
# taken from the PDK's CDL — the deck's reader is a SPICE reader, and a
# subckt call is positional.
#
# The fill cells are excluded: they are physical fill with no ports, not
# logic, and the layout's fill is not what the comparison is about.
set -uo pipefail

WS=/home/node/.jaisiu/workspace
PKG="$WS/jaisiu/packages/photonip"
REL="$WS/release/tt_um_jane_street"
STAGE="$WS/tt-jane-street-lvs"
PDK="$WS/tt-pdk-ci"
CDL="$PDK/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"

echo "=== stage the release ==="
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -a "$REL/." "$STAGE/"

echo
echo "=== write the source schematic ==="
python3 "$(dirname "$0")/write_js_lvs_schematic.py" \
  "$STAGE/nl/tt_um_jane_street.nl.v" \
  "$STAGE/tt_um_jane_street.spice" \
  "$CDL" \
  --pdk-root "$PDK/ihp-sg13cmos5l" 2>&1 | tail -12

if [ ! -s "$STAGE/tt_um_jane_street.spice" ]; then
  echo "no schematic was written; stopping before the deck runs"
  exit 1
fi

echo
echo "=== run the LVS comparison ==="
cd "$PKG" || exit 1
timeout 3000 ./node_modules/.bin/tsx src/cli.ts signoff decks \
  --run "$STAGE" \
  --decks lvs \
  --pdk-root "$PDK" \
  --lvs-schematic "$STAGE/tt_um_jane_street.spice" 2>&1 | tail -45
echo "exit: ${PIPESTATUS[0]}"

echo
echo "=== the outcome ==="
D="$STAGE/harden/tapeout/decks/lvs"
for f in "$D"/lvs_run_*.log "$D"/lvs.log; do
  [ -f "$f" ] || continue
  echo "--- $(basename "$f") ---"
  tail -c 3000 "$f" | tr -d '\000' | tail -25
done

echo
echo "=== the comparison itself ==="
if [ -f "$D/tt_um_jane_street.log" ]; then
  grep -aE "MATCH|mismatch|PASS|FAIL|Netlists|comparison|COMPARE" \
    "$D/tt_um_jane_street.log" 2>/dev/null | tail -20
fi
ls -la "$D" 2>&1 | head -12
