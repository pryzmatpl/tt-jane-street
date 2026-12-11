#!/usr/bin/env bash
# The exact four-call prefix, and what makes it fail.
#
# Three `inv_1` calls read; the fourth, an `and2_1`, does not. Each call
# alone reads. So the failure needs the COMBINATION.
#
# The reader binds nets as it goes, and a net that appears in one call's
# POSITION is a different net from the same name in another's. The first
# three calls connect `net1` as an INPUT to `inv_1`. The fourth connects
# `net1` as an INPUT to `and2_1` -- and `net1` is also the name of a net
# INSIDE `inv_1`'s own body, which the reader has already seen.
#
# So the test is: does the failure follow the net name `net1`, or the
# sequence of calls?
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
  printf "  %-34s : %s\n" "$name" "${out:-<no output>}"
}

INV='X1 sg13cmos5l_inv_1 _044_ net1 VDD VSS
X2 sg13cmos5l_inv_1 _045_ net273 VDD VSS
X3 sg13cmos5l_inv_1 _046_ net21625 VDD VSS'

echo "=== the exact four calls ==="
try "the real four" "$INV
X4 sg13cmos5l_and2_1 engine_we net6485 net1 VDD VSS"

echo
echo "=== the fourth call with a DIFFERENT third net ==="
try "net1 replaced by netzz" "$INV
X4 sg13cmos5l_and2_1 engine_we net6485 netzz VDD VSS"

echo
echo "=== three inv_1 calls whose nets avoid net1 ==="
try "no net1 anywhere" 'X1 sg13cmos5l_inv_1 _044_ na VDD VSS
X2 sg13cmos5l_inv_1 _045_ nb VDD VSS
X3 sg13cmos5l_inv_1 _046_ nc VDD VSS
X4 sg13cmos5l_and2_1 engine_we net6485 net1 VDD VSS'

echo
echo "=== is it the and2_1 at all? ==="
try "fourth is another inv_1" "$INV
X4 sg13cmos5l_inv_1 _047_ net1 VDD VSS"

echo
echo "=== does the ORDER matter? ==="
try "and2_1 FIRST" "X0 sg13cmos5l_and2_1 engine_we net6485 net1 VDD VSS
$INV"
