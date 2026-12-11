#!/usr/bin/env bash
# Three calls, with and without the include.
#
# The per-cell probe read fine and the real file does not, and the only
# difference between the two probes is the `.include` line and the
# `.subckt` wrapper. This takes the three-call file and varies exactly
# those two things.
#
# One hypothesis is worth naming: the CDL's `.ENDS` has no cell name
# (`.ENDS`, not `.ENDS sg13cmos5l_inv_1`). A reader that treats a bare
# `.ENDS` as ending the FIRST open subcircuit would leave the definitions
# in a state where a later call meets a circuit whose pin list it has
# already consumed.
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

SRC="$STAGE/tt_um_jane_street.spice"

# The head: everything up to and including the .subckt line, as the
# writer emits it.
python3 - "$SRC" "$D/head.txt" <<'PY'
import sys
src, out = sys.argv[1], sys.argv[2]
lines = open(src, errors="replace").read().splitlines()
head = []
for line in lines:
    head.append(line)
    if line.startswith(".subckt"):
        break
open(out, "w").write("\n".join(head) + "\n")
PY

CALLS='X_132_ sg13cmos5l_inv_1 _044_ net1 VDD VSS
X_133_ sg13cmos5l_inv_1 _045_ net273 VDD VSS
X_134_ sg13cmos5l_inv_1 _046_ net21625 VDD VSS'

# 1: include, wrapped.
cat > "$D/with.spice" <<EOF
.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"
.subckt top
$CALLS
.ends top
EOF

# 2: no include, wrapped.
cat > "$D/without.spice" <<EOF
.subckt top
$CALLS
.ends top
EOF

# 3: include, unwrapped.
cat > "$D/unwrapped.spice" <<EOF
.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"
$CALLS
EOF

# 4: the definition written out by hand, wrapped.
cat > "$D/hand.spice" <<'EOF'
.SUBCKT sg13cmos5l_inv_1 Y A VDD VSS
MN0 Y A VSS VSS sg13_lv_nmos m=1 w=740.00n l=130.00n ng=1
MP0 Y A VDD VDD sg13_lv_pmos m=1 w=1.12u l=130.00n ng=1
.ENDS
.subckt top
X_132_ sg13cmos5l_inv_1 _044_ net1 VDD VSS
X_133_ sg13cmos5l_inv_1 _045_ net273 VDD VSS
X_134_ sg13cmos5l_inv_1 _046_ net21625 VDD VSS
.ends top
EOF

# 5: the REAL file's head and its first three calls -- the top cell name
#    and the instance names exactly as the writer emits them.
{
  cat "$D/head.txt"
  grep -E "^X" "$SRC" | head -n 3
  echo ".ends tt_um_jane_street"
} > "$D/real3.spice"

for F in with without unwrapped hand real3; do
  printf "=== %-10s : " "$F.spice"
  docker run --rm \
    -w /work/.lvsprobe \
    -v "$HOST_STAGE:/work" \
    -v "$HOST_PDK:/pdk:ro" \
    --entrypoint klayout \
    ghcr.io/librelane/librelane:3.1.0rc1 \
    -b -r probe.lvs \
    -rd "schematic=/work/.lvsprobe/$F.spice" 2>&1 | grep -aoE "PROBE: read ok|[0-9]+ expected, got [0-9]+|Pin count mismatch[^\"]*" | head -2
  echo
done
