#!/usr/bin/env bash
# Does the reader match a call against ITS OWN definition, or against the
# first one it saw?
#
# The evidence so far: three `inv_1` calls (4 pins) followed by an
# `and2_1` (5 pins) gives "4 expected, got 5"; the other order gives
# "5 expected, got 4". Every call matches its CDL declaration exactly, and
# every call reads fine on its own.
#
# So the reader appears to apply ONE width to the whole subcircuit. If so,
# a subcircuit whose calls are all the SAME width reads fine -- which
# would explain why the per-cell probe passed.
#
# The test: two calls of the SAME cell in one subcircuit, and two calls of
# DIFFERENT cells of the SAME width in one subcircuit. Then the same two
# cells of DIFFERENT widths.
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

try() {
  local name="$1" body="$2"
  {
    echo '.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"'
    echo ".subckt top"
    printf '%s\n' "$body"
    echo ".ends top"
  } > "$D/wrap.spice"
  local out
  out=$(docker run --rm \
    -w /work/.lvsprobe \
    -v "$HOST_STAGE:/work" \
    -v "$HOST_PDK:/pdk:ro" \
    --entrypoint klayout \
    ghcr.io/librelane/librelane:3.1.0rc1 \
    -b -r probe.lvs \
    -rd "schematic=/work/.lvsprobe/wrap.spice" 2>&1 | grep -aoE "PROBE: read ok|[0-9]+ expected, got [0-9]+" | head -1)
  printf "  %-44s : %s\n" "$name" "${out:-<no output>}"
}

echo "=== two calls of the SAME cell ==="
try "inv_1 + inv_1 (4 and 4)" 'X1 sg13cmos5l_inv_1 a1 b1 VDD VSS
X2 sg13cmos5l_inv_1 a2 b2 VDD VSS'

echo
echo "=== two DIFFERENT cells of the SAME width ==="
try "and2_1 + and2_2 (5 and 5)" 'X1 sg13cmos5l_and2_1 a1 b1 c1 VDD VSS
X2 sg13cmos5l_and2_2 a2 b2 c2 VDD VSS'

echo
echo "=== two DIFFERENT cells of DIFFERENT widths ==="
try "inv_1 + and2_1 (4 and 5)" 'X1 sg13cmos5l_inv_1 a1 b1 VDD VSS
X2 sg13cmos5l_and2_1 a2 b2 c2 VDD VSS'

echo
echo "=== the CDL's own widths, for the record ==="
for c in sg13cmos5l_inv_1 sg13cmos5l_and2_1 sg13cmos5l_and2_2 sg13cmos5l_buf_8 sg13cmos5l_antennanp; do
  L=$(grep -iE "^\.SUBCKT[[:space:]]+$c\b" "$PDK/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl" | head -1)
  printf "  %-28s %d pins\n" "$c" "$(( $(echo "$L" | wc -w) - 2 ))"
done
