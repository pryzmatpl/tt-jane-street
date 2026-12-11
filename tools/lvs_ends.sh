#!/usr/bin/env bash
# Is the reader using the CDL's FIRST circuit, the first CALL's cell, or
# something else?
#
# The evidence so far:
#   - a subcircuit whose calls all have the SAME width reads
#   - a subcircuit whose calls have DIFFERENT widths fails, and the
#     message names the FIRST call's width
#   - the message says "4 expected" when the first call is a 4-pin cell,
#     and "5 expected" when the first call is a 5-pin cell
#
# So the reader compares every call against the FIRST call's cell. That is
# what a reader does when it cannot resolve a call's cell by name and
# falls back to the last definition it built.
#
# The question: WHY can it not resolve the name? The CDL declares
# sg13cmos5l_inv_1 explicitly, and the call names it exactly.
#
# The CDL's structure is the suspect: its `.ENDS` lines have NO cell name.
# A reader that treats `.ENDS` as "close the current subcircuit" needs the
# name to match. If the CDL's bare `.ENDS` leaves the reader's circuit
# table confused, every lookup after the first definition would resolve
# to the wrong circuit.
#
# The test: the same file with the CDL's `.ENDS` lines GIVEN their cell
# names.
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
  printf "  %-44s : %s\n" "$name" "${out:-<no output>}"
}

CALLS='X1 sg13cmos5l_inv_1 a1 b1 VDD VSS
X2 sg13cmos5l_and2_1 a2 b2 c2 VDD VSS'

# 1: the CDL as it is.
{
  echo '.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"'
  echo ".subckt top"
  printf '%s\n' "$CALLS"
  echo ".ends top"
} > "$D/as_is.spice"

# 2: the CDL with its .ENDS given their cell names.
python3 - "$PDK/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl" "$D/named.spice" <<'PY'
import re, sys
cdl, out = sys.argv[1], sys.argv[2]
text = open(cdl, errors="replace").read()
current = None
fixed = []
for line in text.splitlines():
    m = re.match(r"^\.SUBCKT\s+(\S+)", line, re.I)
    if m:
        current = m.group(1)
    if re.match(r"^\.ENDS\s*$", line, re.I) and current:
        line = f".ENDS {current}"
    fixed.append(line)
open(out, "w").write("\n".join(fixed) + "\n")
PY
{
  cat "$D/named.spice"
  echo ".subckt top"
  printf '%s\n' "$CALLS"
  echo ".ends top"
} >> "$D/named.spice"

# 3: the two definitions, hand written, WITH named .ENDS.
cat > "$D/hand2.spice" <<'EOF'
.SUBCKT sg13cmos5l_inv_1 Y A VDD VSS
MN0 Y A VSS VSS sg13_lv_nmos m=1 w=740.00n l=130.00n ng=1
.ENDS sg13cmos5l_inv_1
.SUBCKT sg13cmos5l_and2_1 X A B VDD VSS
MN0 net1 A net2 VSS sg13_lv_nmos m=1 w=640.00n l=130.00n ng=1
.ENDS sg13cmos5l_and2_1
.subckt top
X1 sg13cmos5l_inv_1 a1 b1 VDD VSS
X2 sg13cmos5l_and2_1 a2 b2 c2 VDD VSS
.ends top
EOF

# 4: the two definitions, hand written, with BARE .ENDS.
cat > "$D/hand3.spice" <<'EOF'
.SUBCKT sg13cmos5l_inv_1 Y A VDD VSS
MN0 Y A VSS VSS sg13_lv_nmos m=1 w=740.00n l=130.00n ng=1
.ENDS
.SUBCKT sg13cmos5l_and2_1 X A B VDD VSS
MN0 net1 A net2 VSS sg13_lv_nmos m=1 w=640.00n l=130.00n ng=1
.ENDS
.subckt top
X1 sg13cmos5l_inv_1 a1 b1 VDD VSS
X2 sg13cmos5l_and2_1 a2 b2 c2 VDD VSS
.ends top
EOF

echo "=== the shapes ==="
try "the CDL as it is"            "as_is.spice"
try "the CDL with named .ENDS"    "named.spice"
try "hand written, named .ENDS"   "hand2.spice"
try "hand written, bare .ENDS"    "hand3.spice"
