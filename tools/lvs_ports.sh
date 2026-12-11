#!/usr/bin/env bash
# The reader counts a call's pins against the CALLED circuit's PORT LIST.
#
# The split failed with "3 expected, got 4": the split subcircuits were
# declared as `.subckt part4` with NO port list, and the reader compared
# the call's nets against the port list -- which was empty, or had some
# other width.
#
# So the rule is: a call must have exactly as many nets as the called
# circuit declares PINS. The PDK's library cells declare theirs. The
# problem is the TOP circuit -- the design's own subcircuit -- declares
# the design's PORTS, and the reader is matching the design's CALLS
# against that port list.
#
# That is the shape the reader cannot handle: a top subcircuit whose
# declared ports are the design's I/O, and whose body calls library cells
# of several widths.
#
# The way out: the top subcircuit should declare the pins of the CELL it
# is calling -- i.e. the schematic should be FLAT at the library-cell
# level, with the design's top circuit being the one whose ports are the
# library cells' widths...
#
# Or: the reader wants the design's subcircuit to have NO ports of its
# own and the calls to carry the design's I/O as ordinary nets. That is
# tried here, along with a top whose port list is copied from the first
# cell.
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
  printf '%s\n' "$body" > "$D/wrap.spice"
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

INC='.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"'

echo "=== the top subcircuit's OWN port list ==="
try "top with no ports" "$INC
.subckt top
X1 sg13cmos5l_inv_1 a1 b1 VDD VSS
X2 sg13cmos5l_and2_1 a2 b2 c2 VDD VSS
.ends top"

try "top with 5 ports" "$INC
.subckt top p1 p2 p3 p4 p5
X1 sg13cmos5l_inv_1 a1 b1 VDD VSS
X2 sg13cmos5l_and2_1 a2 b2 c2 VDD VSS
.ends top"

try "top with 4 ports" "$INC
.subckt top p1 p2 p3 p4
X1 sg13cmos5l_inv_1 a1 b1 VDD VSS
X2 sg13cmos5l_and2_1 a2 b2 c2 VDD VSS
.ends top"

echo
echo "=== does the reader want the call's nets to match the top's ports? ==="
try "all calls use the top's ports" "$INC
.subckt top p1 p2 p3 p4 p5
X1 sg13cmos5l_inv_1 p1 p2 p3 p4
X2 sg13cmos5l_and2_1 p1 p2 p3 p4 p5
.ends top"

echo
echo "=== a call to a subcircuit that declares NO pins ==="
try "part with no pins, called with 5" "$INC
.subckt part
X1 sg13cmos5l_and2_1 a2 b2 c2 VDD VSS
.ends part
.subckt top
X2 part n1 n2 n3 n4 n5
.ends top"

try "part with 5 pins, called with 5" "$INC
.subckt part p1 p2 p3 p4 p5
X1 sg13cmos5l_and2_1 a2 b2 c2 VDD VSS
.ends part
.subckt top
X2 part n1 n2 n3 n4 n5
.ends top"
