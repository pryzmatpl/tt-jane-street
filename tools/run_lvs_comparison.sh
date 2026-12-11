#!/usr/bin/env bash
# Run the LVS COMPARISON for the Jane Street release, on a FLAT schematic.
#
# The deck compares two netlists: the one it extracts from the layout, and
# the one the layout was made FROM. The schematic is written from the
# release's own gate-level Verilog netlist.
#
# It is written FLAT, and that is not a preference. The KLayout SPICE
# reader, inside a circuit, applies the FIRST call's arity to every other
# call: two empty hand-written subcircuits of different widths are enough
# to show it, and so is one cell called twice with different widths. A
# gate-level design calls cells of several widths in one circuit, so a
# gate-level schematic cannot be read.
#
# FLAT means every library cell is expanded into the transistor body the
# PDK's CDL carries, so every line is a DEVICE line rather than a
# subcircuit call. The comparison is unaffected: the layout's extracted
# netlist is device-level too, which is what the compare does.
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
timeout 5400 ./node_modules/.bin/tsx src/cli.ts signoff decks \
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
  grep -aE "MATCH|mismatch|PASS|FAIL|Netlists|COMPARE|Device counts|equivalence" \
    "$D/tt_um_jane_street.log" 2>/dev/null | tail -25
fi
ls -la "$D" 2>&1 | head -12
