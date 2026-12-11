#!/usr/bin/env bash
# The clock's share of the demand, measured from the GUIDE.
#
# The guide and the database use the SAME net names -- OpenROAD's guide
# writer renames the signal nets `_00000_`... in the DATABASE itself, so
# the net at index N in the database is `_N_` in the guide. That is what
# makes the measurement possible without a mapping file.
#
# So: the clock nets are the ones whose names begin with "clk", and their
# demand is read from the guide's own boxes.
#
# The measurement is the same one the database would give -- each
# segment's extent divided by the layer's pitch -- but taken from the
# guide, because the guide's boxes are unambiguous where the database's
# segment accessors were not.
set -uo pipefail

WS=/home/node/.jaisiu/workspace
REPO="$WS/tt-jane-street"
GUIDE="${1:-$REPO/gpu/after_grt.guide}"

python3 - "$GUIDE" <<'PY'
import re
import sys
from collections import defaultdict

PITCH_UM = {"Metal1": 0.48, "Metal2": 0.48, "Metal3": 0.48, "Metal4": 0.48}
NET = re.compile(r"^(\S+)$")
BOX = re.compile(r"^\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\S+)\s*$")

clock_demand = defaultdict(float)
signal_demand = defaultdict(float)
clock_nets = set()
signal_nets = set()
layer_order = []
net = None
in_body = False

with open(sys.argv[1], "r", errors="replace") as handle:
    for line in handle:
        s = line.strip()
        if not s:
            continue
        if s == "(":
            in_body = True
            continue
        if s == ")":
            in_body = False
            net = None
            continue
        if in_body and net is not None:
            box = BOX.match(line)
            if not box:
                continue
            x0, y0, x1, y1 = (int(box.group(i)) for i in range(1, 5))
            layer = box.group(5)
            if layer not in layer_order:
                layer_order.append(layer)
            tracks = max(abs(x1 - x0), abs(y1 - y0)) / 1000.0 / PITCH_UM.get(layer, 0.48)
            # The clock's nets keep their names; the signal nets were
            # renumbered `_NNNNN_`. That is what identifies them.
            if net.startswith("clk"):
                clock_demand[layer] += tracks
                clock_nets.add(net)
            else:
                signal_demand[layer] += tracks
                signal_nets.add(net)
            continue
        if not in_body:
            m = NET.match(s)
            if m:
                net = m.group(1)

print(f"  clock nets  : {len(clock_nets)}")
print(f"  signal nets : {len(signal_nets)}")
print()
print("  layer      clock tracks   clock share   signal tracks      total")
for layer in layer_order:
    c = clock_demand[layer]
    g = signal_demand[layer]
    tot = c + g
    share = 100 * c / tot if tot else 0
    print(f"  {layer:8} {c:>13.0f} {share:>13.2f}% {g:>15.0f} {tot:>9.0f}")

tc = sum(clock_demand.values())
ts = sum(signal_demand.values())
print()
print(f"  the clock is {100*tc/(tc+ts):.2f}% of all the demand")
m3 = clock_demand["Metal3"] + signal_demand["Metal3"]
if m3:
    print(f"  the clock is {100*clock_demand['Metal3']/m3:.2f}% of Metal3's")
PY
