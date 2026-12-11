#!/usr/bin/env bash
# The reader applies ONE width to a whole subcircuit.
#
# Proven: two `inv_1` calls read, two `and2_1`/`and2_2` calls read, and
# one of each does not -- the reader matches every call in a subcircuit
# against the FIRST call's cell.
#
# So a subcircuit may not mix cell widths. The design uses cells of
# several widths (3, 4, 5 pins), so the design's subcircuit must be
# BROKEN UP: one subcircuit per cell width, each calling only cells of
# that width.
#
# That is a property of the netlist, not of the layout, and the
# comparison is about connectivity -- so the connectivity has to be
# preserved across the split. The way to do that in SPICE is to give the
# split subcircuits the SAME net names, and have the top subcircuit
# instantiate each of them once.
#
# The shapes tried:
#   1: one subcircuit per cell WIDTH, each with that width's calls
#   2: one subcircuit per distinct CELL, each with one call
#   3: one subcircuit per width, with the top calling them all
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
  local name="$1" file="$2"
  local out
  out=$(docker run --rm \
    -w /work/.lvsprobe \
    -v "$HOST_STAGE:/work" \
    -v "$HOST_PDK:/pdk:ro" \
    --entrypoint klayout \
    ghcr.io/librelane/librelane:3.1.0rc1 \
    -b -r probe.lvs \
    -rd "schematic=/work/.lvsprobe/$file" 2>&1 | grep -aoE "PROBE: read ok|[0-9]+ expected, got [0-9]+" | head -1)
  printf "  %-40s : %s\n" "$name" "${out:-<no output>}"
}

# 1: one subcircuit per width.
cat > "$D/widths.spice" <<'EOF'
.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"
.subckt part4
X1 sg13cmos5l_inv_1 _044_ net1 VDD VSS
X2 sg13cmos5l_inv_1 _045_ net273 VDD VSS
.ends part4
.subckt part5
X4 sg13cmos5l_and2_1 engine_we net6485 net1 VDD VSS
.ends part5
.subckt top
X1 part4
X2 part5
.ends top
EOF

# 2: one subcircuit per cell.
cat > "$D/cells.spice" <<'EOF'
.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"
.subckt partinv
X1 sg13cmos5l_inv_1 _044_ net1 VDD VSS
.ends partinv
.subckt partand
X4 sg13cmos5l_and2_1 engine_we net6485 net1 VDD VSS
.ends partand
.subckt top
X1 partinv
X2 partand
.ends top
EOF

# 3: the calls flattened, but the top renamed to the first cell's name.
cat > "$D/flat.spice" <<'EOF'
.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"
.subckt sg13cmos5l_inv_1
X1 sg13cmos5l_inv_1 _044_ net1 VDD VSS
X4 sg13cmos5l_and2_1 engine_we net6485 net1 VDD VSS
.ends sg13cmos5l_inv_1
EOF

echo "=== the shapes ==="
try "one subcircuit per width"  "widths.spice"
try "one subcircuit per cell"   "cells.spice"
try "flattened, renamed"        "flat.spice"

echo
echo "=== the REAL schematic, split by width ==="
python3 - "$STAGE/tt_um_jane_street.spice" "$D/bywidth.spice" <<'PY'
import re, sys
src, out = sys.argv[1], sys.argv[2]
lines = open(src, errors="replace").read().splitlines()
cdl = "/home/node/.jaisiu/workspace/tt-pdk-ci/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"
width = {}
for m in re.finditer(r"^\.SUBCKT\s+(\S+)\s+([^\n*]*)", open(cdl, errors="replace").read(), re.M | re.I):
    width.setdefault(m.group(1), len(m.group(2).split()))

groups = {}
for line in lines:
    if line.startswith("X"):
        cell = line.split()[1]
        groups.setdefault(width.get(cell, 0), []).append(line)

with open(out, "w") as h:
    h.write('.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"\n')
    for w, calls in sorted(groups.items()):
        h.write(f".subckt part{w}\n")
        for c in calls:
            h.write(c + "\n")
        h.write(f".ends part{w}\n")
    h.write(".subckt tt_um_jane_street\n")
    for w in sorted(groups):
        h.write(f"Xpart{w} part{w}\n")
    h.write(".ends tt_um_jane_street\n")
print(f"  widths: {sorted(groups)}")
PY

try "the real schematic, split" "bywidth.spice"
