#!/usr/bin/env bash
# The workaround, if there is one.
#
# What is known:
#   - the reader builds a circuit from a call and takes the FIRST call's
#     arity as the arity of that circuit
#   - a circuit whose calls all have the same arity reads
#   - the reader does NOT resolve a call's cell by name: one cell called
#     twice with different widths fails too
#
# The remaining shape: make every call in every circuit have the SAME
# arity, by giving each library cell its own subcircuit whose arity is
# uniform, and having the design's top call those.
#
# The trick is that a subcircuit's arity is the arity of its FIRST call.
# So a per-cell wrapper subcircuit must itself call cells of one arity --
# which it does, because it calls exactly one cell.
#
# But the design's top calls many wrappers of different arities. So the
# top must also be uniform. The way to do that: give the top ONE call --
# to a subcircuit that holds everything else -- and make that one call
# uniform with the top's own arity.
#
# The shapes:
#   1: per-cell wrappers, all called with the same net count
#   2: per-width wrappers, called with the same net count
#   3: the design FLATTENED to devices -- every library cell expanded
#      into its transistor body, so every "call" is a device line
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

# 1: per-cell wrappers, called with the same net count.
cat > "$D/wrappers.spice" <<'EOF'
.SUBCKT c4 A B VDD VSS
.ENDS c4
.SUBCKT c5 A B C VDD VSS
.ENDS c5
.subckt w4
X1 c4 a1 b1 VDD VSS
.ends w4
.subckt w5
X1 c5 a2 b2 c2 VDD VSS
.ends w5
.subckt top
X1 w4 n1 n2 n3 n4 n5
X2 w5 n1 n2 n3 n4 n5
.ends top
EOF

# 2: the design flattened to devices -- the library cell expanded into
#    its transistor body, with the body's nets RENAMED per instance so
#    two instances of one cell do not share internal nets.
python3 - "$PDK/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl" "$D/flat.spice" <<'PY'
import re, sys
cdl, out = sys.argv[1], sys.argv[2]
text = open(cdl, errors="replace").read()

bodies = {}
for m in re.finditer(r"^\.SUBCKT\s+(\S+)\s+([^\n*]*)\n(.*?)^\.ENDS\s*$", text, re.M | re.S):
    bodies[m.group(1)] = (m.group(2).split(), m.group(3))

# The design's calls, from the schematic.
src = "/home/node/.jaisiu/workspace/tt-jane-street-lvs/tt_um_jane_street.spice"
calls = []
for line in open(src, errors="replace"):
    if line.startswith("X"):
        parts = line.split()
        calls.append((parts[1], parts[2], parts[3:]))

internal = set()
for cell, (pins, body) in bodies.items():
    for line in body.splitlines():
        line = line.strip()
        if not line or line.startswith("*"):
            continue
        parts = line.split()
        for p in parts[1:]:
            if p.startswith("net") or p.isdigit():
                internal.add(p)

with open(out, "w") as h:
    h.write("* the design, flattened to devices\n")
    h.write(".subckt tt_um_jane_street\n")
    for cell, inst, nets in calls:
        if cell not in bodies:
            continue
        pins, body = bodies[cell]
        # The call's nets map onto the cell's SIGNAL pins, in order; the
        # power pins take their own names.
        sig_pins = [p for p in pins if p not in ("VDD", "VSS", "VPWR", "VGND")]
        call_nets = [n for n, p in zip(nets, pins) if p not in ("VDD", "VSS", "VPWR", "VGND")]
        mapping = dict(zip(sig_pins, call_nets))
        for line in body.splitlines():
            s = line.strip()
            if not s or s.startswith("*"):
                continue
            parts = s.split()
            parts[1:] = [
                mapping.get(p, f"{inst}_{p}") if p not in ("VDD", "VSS") else p
                for p in parts[1:]
            ]
            h.write(" ".join(parts) + "\n")
    h.write(".ends tt_um_jane_street\n")
print("  flattened calls:", len(calls))
PY

echo "=== the shapes ==="
try "per-cell wrappers, uniform calls" "wrappers.spice"
try "the design flattened to devices" "flat.spice"
