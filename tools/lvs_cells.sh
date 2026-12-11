#!/usr/bin/env bash
# Which CELL does the reader object to, and with how many pins?
#
# The failure is "4 expected, got 5" at a call. Every library cell's CDL
# declaration has five pins (X/Y A B VDD VSS) for a two-input gate. So
# either the reader is resolving the cell to a definition of its own, or
# the CDL's declaration is not the one being read.
#
# Each cell the design uses is tried on its own, inside a proper .subckt,
# with the CDL included. The one that fails is the culprit.
set -uo pipefail

STAGE=/home/node/.jaisiu/workspace/tt-jane-street-lvs
PDK=/home/node/.jaisiu/workspace/tt-pdk-ci
HOST_STAGE="${HOST_STAGE:-/home/piotro/.jaisiu/workspace/tt-jane-street-lvs}"
HOST_PDK="${HOST_PDK:-/home/piotro/.jaisiu/workspace/tt-pdk-ci}"

D="$STAGE/.lvsprobe"
mkdir -p "$D"

cat > "$D/probe.lvs" <<'LVS'
reader = RBA::NetlistSpiceReader.new
schematic($schematic, reader)
puts "PROBE: read ok"
LVS

# The cells the design actually uses, taken from the schematic itself.
CELLS=$(grep -oE "^X[A-Za-z0-9_]+ sg13cmos5l_[A-Za-z0-9_]+" "$STAGE/tt_um_jane_street.spice" \
  | awk '{print $2}' | sort -u)

echo "cells used: $(echo "$CELLS" | wc -l)"

FAILED=0
for CELL in $CELLS; do
  # The CDL's own pin list for this cell.
  PINS=$(grep -iE "^\.SUBCKT[[:space:]]+$CELL[[:space:]]" \
    "$PDK/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl" \
    | head -1 | sed "s/^\.SUBCKT[[:space:]]\+$CELL[[:space:]]*//")
  NCDL=$(echo "$PINS" | wc -w)

  cat > "$D/one.spice" <<EOF
.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"
.subckt top
X1 $CELL $(echo "$PINS" | tr ' ' '\n' | grep -vE '^(VDD|VSS)$' | tr '\n' ' ')VDD VSS
.ends top
EOF

  OUT=$(docker run --rm \
    -w /work/.lvsprobe \
    -v "$HOST_STAGE:/work" \
    -v "$HOST_PDK:/pdk:ro" \
    --entrypoint klayout \
    ghcr.io/librelane/librelane:3.1.0rc1 \
    -b -r probe.lvs \
    -rd "schematic=/work/.lvsprobe/one.spice" 2>&1 | grep -aoE "PROBE: read ok|[0-9]+ expected, got [0-9]+" | head -1)

  case "$OUT" in
    "PROBE: read ok") ;;
    *)
      echo "  FAIL $CELL (cdl pins=$NCDL): $OUT"
      FAILED=$((FAILED + 1))
      ;;
  esac
done

echo
echo "cells that failed alone: $FAILED"
