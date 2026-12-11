#!/usr/bin/env bash
# The fourth call, alone, with the design's own net names.
#
# The sweep found it: three `inv_1` calls read, the fourth -- an `and2_1`
# -- does not. The per-cell probe tried `and2_1` with the CDL's PIN NAMES
# as its net names (n1, n2, ...), which read fine. The real call uses the
# design's net names. So the difference is in the NETS, not the cell.
#
# Each candidate net is varied, one at a time, to find the one that the
# reader objects to.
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
  printf 'X1 sg13cmos5l_and2_1 %s\n' "$body" > "$D/one.spice"
  {
    echo '.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"'
    echo ".subckt top"
    cat "$D/one.spice"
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
  printf "  %-28s : %s\n" "$name" "${out:-<no output>}"
}

echo "=== the fourth call, and its variants ==="
try "the real nets"      'engine_we net6485 net1 VDD VSS'
try "plain names"        'out1 in1 in2 VDD VSS'
try "only engine_we"     'engine_we in1 in2 VDD VSS'
try "only net6485"       'out1 net6485 in2 VDD VSS'
try "only net1"          'out1 in1 net1 VDD VSS'
try "no VDD/VSS"         'engine_we net6485 net1'
try "cell _2 instead"    'engine_we net6485 net1 VDD VSS'

echo
echo "=== the net names the design uses ==="
grep -oE "^X[A-Za-z0-9_]+ sg13cmos5l_[A-Za-z0-9_]+ .*" "$STAGE/tt_um_jane_street.spice" \
  | awk '$2=="sg13cmos5l_and2_1" {print "  " $3, $4, $5}' | head -5
