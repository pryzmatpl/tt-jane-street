#!/usr/bin/env bash
# The smallest possible reproduction.
#
# Two hand-written definitions, two calls, no devices in the bodies, no
# shared nets. If THIS fails, the reader's behaviour is about the CALLS
# alone and the PDK's cells are irrelevant.
#
# The variants:
#   1: two different-width cells, no devices in the bodies
#   2: two different-width cells, bodies present
#   3: one cell, two calls of different widths (the call is malformed)
#   4: two different-width cells, and the SECOND call comes first
#   5: two different-width cells, in two SEPARATE top subcircuits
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
  printf "  %-46s : %s\n" "$name" "${out:-<no output>}"
}

echo "=== 1: two widths, empty bodies ==="
try "empty bodies" '.SUBCKT c4 A B VDD VSS
.ENDS c4
.SUBCKT c5 A B C VDD VSS
.ENDS c5
.subckt top
X1 c4 a1 b1 VDD VSS
X2 c5 a2 b2 c2 VDD VSS
.ends top'

echo
echo "=== 2: two widths, bodies present ==="
try "with bodies" '.SUBCKT c4 A B VDD VSS
MN0 A B VSS VSS nmos
.ENDS c4
.SUBCKT c5 A B C VDD VSS
MN0 A B VSS VSS nmos
.ENDS c5
.subckt top
X1 c4 a1 b1 VDD VSS
X2 c5 a2 b2 c2 VDD VSS
.ends top'

echo
echo "=== 3: one cell, two calls of different widths ==="
try "one cell, two widths" '.SUBCKT c4 A B VDD VSS
.ENDS c4
.subckt top
X1 c4 a1 b1 VDD VSS
X2 c4 a2 b2 c2 VDD VSS
.ends top'

echo
echo "=== 4: the wider call FIRST ==="
try "wider call first" '.SUBCKT c4 A B VDD VSS
.ENDS c4
.SUBCKT c5 A B C VDD VSS
.ENDS c5
.subckt top
X2 c5 a2 b2 c2 VDD VSS
X1 c4 a1 b1 VDD VSS
.ends top'

echo
echo "=== 5: two separate top subcircuits ==="
try "separate tops" '.SUBCKT c4 A B VDD VSS
.ENDS c4
.SUBCKT c5 A B C VDD VSS
.ENDS c5
.subckt t4
X1 c4 a1 b1 VDD VSS
.ends t4
.subckt t5
X2 c5 a2 b2 c2 VDD VSS
.ends t5'
