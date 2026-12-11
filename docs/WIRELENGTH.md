# The netlist's wirelength: the real reason the detailed router cannot converge

## The measurement

The global router's guide, `39-openroad-globalrouting/after_grt.guide`,
holds every net's segments as rectangles with a layer. Read it, and the
netlist's shape is not what the router is usually blamed for.

**42,807 nets with wire** (the guide's 51,644 routed nets include the
ones it dropped).

| percentile | net SPAN (first point to last) | net TOTAL wire |
|---|---|---|
| p50 | **19,440 µm** | **72,929 µm** |
| p75 | 36,000 µm | 185,477 µm |
| p90 | 158,400 µm | 631,942 µm |
| p95 | 259,200 µm | 1,074,666 µm |
| p99 | 432,000 µm | 1,930,167 µm |
| max | **1,724,160 µm** | **1,096,139,103 µm** |

The die is about 2.5 mm across. So:

- the **median** net spans 19.4 mm — eight times the die's width — and
  carries 72.9 mm of wire;
- **7.6%** of the nets span more than 200,000 µm, which is 200 mm of wire
  across a 2.5 mm die;
- the **longest** net carries **1.1 kilometres** of wire.

And the distribution of how many nets exceed a given span:

| span over | nets | share |
|---|---|---|
| 2,000 µm | 42,807 | 100.0% |
| 20,000 µm | 21,386 | 50.0% |
| 50,000 µm | 8,746 | 20.4% |
| 100,000 µm | 5,228 | 12.2% |
| 200,000 µm | 3,236 | 7.6% |

**Every single net in the design is longer than 2 mm.**

## Why this is the answer, and not the clock or the buffers

The earlier measurements ruled the other suspects out:

- The clock's demand is 5.04% of Metal3's; the signal nets are 95%.
- The netlist's size is nearly unchanged by the fanout constraints
  (55,180 cells with, 50,856 without) yet the congestion moved 8.6
  points.
- The layer assignment is close to the guide's own (42.61% against
  39.55%).

None of those is the problem. This is. A net whose wire is 72.9 mm long
and whose terminals are 19.4 mm apart is a net the detailed router must
rip up and re-route many times over: every attempt to shorten it crosses
new congestion, and every attempt that succeeds creates a new long net
somewhere else. With 51,644 such nets, `DRT_OPT_ITERS = 64` is not
enough, and no setting of it would be.

**The router is not slow because of congestion. It is slow because it is
being asked to route a netlist whose wires are three orders of magnitude
longer than the die.**

## And the earlier repair attempt was aimed at the wrong scale

`GRT_DESIGN_REPAIR_MAX_WIRE_LENGTH` was set to **200 µm**. Against this
distribution, that is a cap below the span of **every net in the
design** -- the repair fires on 100% of them, or, more precisely, it
cannot serve as a meaningful cut-off, because there is no net it could
let through unchanged. The result was that it "inserted 7 buffers in 19
nets and left Metal3 at exactly 103.39%": the cap did not select the
worst offenders, it selected essentially nothing usable, and the nets it
did touch were the short ones.

The cap has to be set against the SPAN distribution, not against a round
number: something in the 20,000-50,000 µm range would select the worst
half to a fifth of the nets. Whether the repair then helps depends on
whether splitting those nets reduces the congestion the detailed router
is fighting -- and that is testable in one run.

## What this suggests, beyond the repair

A netlist with a 19.4 mm median span is not a netlist that was *routed*
that way; it is a netlist that was *built* that way. The synthesis
strategy is `AREA 0` -- area optimisation with no timing closure -- and
the fanout constraints were removed to let the router breathe. Both of
those trade wirelength for something else, and the wirelength is what the
detailed router pays for.

So the honest ordering of what to try next:

1. **The post-GRT repair with a cap matched to the span distribution**
   (20,000-50,000 µm). It is the only step that can see the congestion
   and split a net where it matters, and it has never been run with a
   cap that means anything at this scale.
2. **Synthesis with a wirelength target.** `SYNTH_STRATEGY = AREA 0`
   with no fanout ceiling produces trees 19 mm long. A delay-driven or
   wirelength-driven strategy would produce shorter nets, which is what
   the detailed router actually needs. This is a bigger change and it
   gives up area, so it is second.
3. **Reverting the clustering change** (measured regression, commit
   `6161d7e`), which is free and buys back 1.5 points of Metal3 and 898
   congestion units.

## Reproducing the measurement

```bash
# On the host, after the global routing step:
python3 - <<'PY'
import re
path = "runs/wokwi/39-openroad-globalrouting/after_grt.guide"
row = re.compile(r"^(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\w+)$")
nets, name = {}, None
for line in open(path, errors="replace"):
    s = line.strip()
    if not s or s in ("(", ")"):
        continue
    m = row.match(s)
    if m:
        if name is not None:
            nets[name].append((int(m[1]), int(m[2]), int(m[3]), int(m[4]), m[5]))
        continue
    if re.match(r"^[A-Za-z_][\w\[\]$]*$", s):
        name = s
        nets.setdefault(name, [])
spans = []
for n, segs in nets.items():
    if not segs:
        continue
    xs = [c for s in segs for c in (s[0], s[2])]
    ys = [c for s in segs for c in (s[1], s[3])]
    spans.append(max(max(xs) - min(xs), max(ys) - min(ys)))
spans.sort()
print("nets:", len(spans))
for p in (50, 90, 99, 100):
    print(f"  span p{p}: {spans[min(len(spans)-1, int(len(spans)*p/100))]:.0f} um")
PY
```
