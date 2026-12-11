#!/usr/bin/env bash
# What IS the rule?
#
# The evidence:
#   inv_1 (4 nets) + and2_1 (5 nets), DIFFERENT net names -> fails
#   inv_1 (4 nets) + and2_1 (5 nets), the SAME net names  -> reads
#
# So it is not the WIDTH. It is something about the net names.
#
# The next question: what about a net name that appears in one call as an
# output and in another as an input? The CDL's cells have their output
# FIRST (X A B VDD VSS), and the reader may be inferring direction from
# the order, so a net that is an output in one cell and an input in
# another -- which is every wire in the design -- may be the problem.
#
# The cases:
#   1: the same net names, mixed widths          (known to read)
#   2: different net names, same widths           (known to read)
#   3: different net names, mixed widths          (known to fail)
#   4: the same net names, mixed widths, but the
#      shared net is an OUTPUT in one and an INPUT
#      in the other
#   5: different net names, mixed widths, but no
#      net is shared at all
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
  printf "  %-46s : %s\n" "$name" "${out:-<no output>}"
}

echo "=== the known-good and known-bad ==="
try "same nets, mixed widths" 'X1 sg13cmos5l_inv_1 p1 p2 p3 p4
X2 sg13cmos5l_and2_1 p1 p2 p3 p4 p5'

try "different nets, same widths" 'X1 sg13cmos5l_and2_1 a1 b1 c1 VDD VSS
X2 sg13cmos5l_and2_2 a2 b2 c2 VDD VSS'

try "different nets, mixed widths" 'X1 sg13cmos5l_inv_1 a1 b1 VDD VSS
X2 sg13cmos5l_and2_1 a2 b2 c2 VDD VSS'

echo
echo "=== no net shared, mixed widths ==="
try "no shared net at all" 'X1 sg13cmos5l_inv_1 a1 b1 VDD VSS
X2 sg13cmos5l_and2_1 a2 b2 c2 VDD VSS'

echo
echo "=== one shared net, mixed widths ==="
try "one shared net" 'X1 sg13cmos5l_inv_1 a1 SHARED VDD VSS
X2 sg13cmos5l_and2_1 a2 b2 SHARED VDD VSS'

echo
echo "=== the SAME cell twice, different nets, mixed by construction ==="
try "and2_1 twice, different nets" 'X1 sg13cmos5l_and2_1 a1 b1 c1 VDD VSS
X2 sg13cmos5l_and2_1 a2 b2 c2 VDD VSS'
