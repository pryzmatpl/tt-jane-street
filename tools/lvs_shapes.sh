#!/usr/bin/env bash
# The reader is treating the FIRST call's width as the whole subcircuit's.
#
# Three `inv_1` calls (4 pins each) followed by an `and2_1` (5 pins) gives
# "4 expected, got 5". Put the `and2_1` first and it gives "5 expected,
# got 4". Every call alone reads fine, and every call matches its CDL
# declaration exactly.
#
# So the reader is NOT matching a call against its cell's definition. It
# is matching every call in a subcircuit against the FIRST cell's
# definition -- which is what a reader does when the subcircuit's own
# `.SUBCKT` line is what it treats as the definition of "the call".
#
# That is what happens when the definitions are `.include`d: the reader
# may be resolving the SUBCKT CALL's name against the included circuits,
# and falling back to "the first circuit seen".
#
# The fix, if it is a fix: put the definitions in the file, in the order
# the calls use them, or give each cell its own subcircuit.
#
# Four shapes are tried:
#   1: the definitions INLINE, before the calls (no include)
#   2: the definitions INLINE, one per cell, in call order
#   3: the definitions inlined, and the top subcircuit given the WIDEST
#      cell's width
#   4: the include, but the subcircuit renamed to match the first cell
set -uo pipefail

STAGE=/home/node/.jaisiu/workspace/tt-jane-street-lvs
PDK=/home/node/.jaisiu/workspace/tt-pdk-ci
HOST_STAGE="${HOST_STAGE:-/home/piotro/.jaisiu/workspace/tt-jane-street-lvs}"
HOST_PDK="${HOST_PDK:-/home/piotro/.jaisiu/workspace/tt-pdk-ci}"

D="$STAGE/.lvsprobe"
mkdir -p "$D"
CDL_SRC="$PDK/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"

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

CALLS='X1 sg13cmos5l_inv_1 _044_ net1 VDD VSS
X2 sg13cmos5l_inv_1 _045_ net273 VDD VSS
X3 sg13cmos5l_inv_1 _046_ net21625 VDD VSS
X4 sg13cmos5l_and2_1 engine_we net6485 net1 VDD VSS'

# 1: the definitions inline, no include.
python3 - "$CDL_SRC" "$D/inline.spice" <<'PY'
import sys
cdl, out = sys.argv[1], sys.argv[2]
defs = open(cdl, errors="replace").read()
calls = """X1 sg13cmos5l_inv_1 _044_ net1 VDD VSS
X2 sg13cmos5l_inv_1 _045_ net273 VDD VSS
X3 sg13cmos5l_inv_1 _046_ net21625 VDD VSS
X4 sg13cmos5l_and2_1 engine_we net6485 net1 VDD VSS"""
open(out, "w").write(defs + "\n.subckt top\n" + calls + "\n.ends top\n")
PY

# 2: only the two cells the calls use, inline.
python3 - "$CDL_SRC" "$D/two.spice" <<'PY'
import re, sys
cdl, out = sys.argv[1], sys.argv[2]
text = open(cdl, errors="replace").read()
wanted = {"sg13cmos5l_inv_1", "sg13cmos5l_and2_1"}
blocks = []
for m in re.finditer(r"^\.SUBCKT\s+(\S+).*?^\.ENDS\s*$", text, re.M | re.S):
    if m.group(1) in wanted:
        blocks.append(m.group(0))
calls = """X1 sg13cmos5l_inv_1 _044_ net1 VDD VSS
X2 sg13cmos5l_inv_1 _045_ net273 VDD VSS
X3 sg13cmos5l_inv_1 _046_ net21625 VDD VSS
X4 sg13cmos5l_and2_1 engine_we net6485 net1 VDD VSS"""
open(out, "w").write("\n".join(blocks) + "\n.subckt top\n" + calls + "\n.ends top\n")
PY

# 3: the include, but the calls wrapped so the FIRST cell is the widest.
{
  echo '.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"'
  echo ".subckt top"
  echo "X4 sg13cmos5l_and2_1 engine_we net6485 net1 VDD VSS"
  echo "X1 sg13cmos5l_inv_1 _044_ net1 VDD VSS"
  echo ".ends top"
} > "$D/widestfirst.spice"

# 4: the include, and each call in its own subcircuit.
{
  echo '.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"'
  echo ".subckt top"
  echo "X1 sg13cmos5l_inv_1 _044_ net1 VDD VSS"
  echo ".ends top"
  echo ".subckt top2"
  echo "X4 sg13cmos5l_and2_1 engine_we net6485 net1 VDD VSS"
  echo ".ends top2"
} > "$D/twosubs.spice"

echo "=== the shapes ==="
try "the include, as before"      "with.spice"
try "the definitions inline"      "inline.spice"
try "only the two cells, inline"  "two.spice"
try "the widest cell first"       "widestfirst.spice"
try "one subcircuit per cell"     "twosubs.spice"
