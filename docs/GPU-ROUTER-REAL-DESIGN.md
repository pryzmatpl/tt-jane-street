# The GPU router, on the Jane Street design's own routing

**Result: the GPU router did not beat OpenROAD's router on this design.**
The guide's worst layer carries 39.55% of the demand; the plan's worst layer
carries 42.61%. That is a real result and it is recorded here as one.

The design jams at global routing: Metal3 at 103.39%, and the detailed
router then dies with `DRT-0218 Guide is not connected to design`. So the
question the planner was pointed at is the sharp one — *given the demand
this design has, is there a layer assignment that puts every layer under
its capacity?* — and the answer, measured, is no.

## What was run

| | |
|---|---|
| design | `tt_um_jane_street`, the Jane Street protocol emulator |
| input | OpenROAD's own `after_grt.guide` — 55,135 nets, 4 layers |
| planner | `photonip-gpu-router:rocm`, on the RX 7900 XTX (gfx1100) |
| iterations | 64 |
| unassigned nets | 0 |
| wall time | under a minute for 55,135 nets and 4 layers |

The guide is the right input because it is the router's own decision
record: for every net, the layers it chose and the box each segment
occupies.

## The measurement, and why it is like-for-like

This is the part that needed care.

OpenROAD's congestion report is in **its** units:

```
Layer    Resource    Demand    Usage (%)    Max H / Max V / Congestion
Metal2   212597      201136    94.61%       3 / 5 / 2308
Metal3   261030      269868    103.39%      18 / 2 / 22967
Metal4   210102      157612    75.02%       4 / 4 / 2048
```

The guide records **geometry** — a box per segment, per layer — and those
boxes are bounding boxes, not track occupancy. The two are different
quantities, and the proof is that the implied unit differs per layer:

| layer | guide's span sum | OpenROAD's demand | implied db-units per track |
|---|---|---|---|
| Metal2 | 3,770,140,320 | 201,136 | 18,744 |
| Metal3 | 3,207,825,360 | 269,868 | 11,887 |
| Metal4 | 1,341,867,600 | 157,612 | 8,514 |

If they were the same quantity, the ratio would be constant. It is not, so
adding a guide-derived number to an OpenROAD-derived one would have
produced a confident wrong answer.

So both sides are measured the same way: **the total demand per layer, in
tracks, from the guide's own segments at the PDK's own pitch** (0.48 µm for
all four metals, from `libs.ref/sg13cmos5l_stdcell/lef/sg13cmos5l_tech.lef`).

The guide's balance, in that measure:

| layer | demand (tracks) | share |
|---|---|---|
| Metal1 | 2,526,318 | 12.72% |
| Metal2 | 7,854,459 | 39.55% |
| Metal3 | 6,682,970 | 33.65% |
| Metal4 | 2,795,558 | 14.08% |

And the plan's:

| layer | plan demand | share | shift |
|---|---|---|---|
| Metal1 | 18,416 | 11.70% | −1.02 |
| Metal2 | 28,333 | 18.00% | −21.55 |
| Metal3 | 43,589 | 27.69% | −5.96 |
| Metal4 | 67,060 | 42.61% | **+28.53** |

The plan's absolute numbers are smaller because the planner assigns each
net to **one** layer, while the guide has nets spanning several. That is
the planner's premise, and it is why the *share* is the comparable number
and not the total.

**Worst-layer share: the guide 39.55%, the plan 42.61%.**

## What this means

The GPU router did not find a better assignment than OpenROAD's router
made. The plan shifted demand off Metal2 and Metal3 — exactly what it was
asked to do — and piled it onto Metal4, which had the headroom. And
Metal4 then became the congested layer.

That is the honest answer to the question, and it is worth stating plainly
because it changes where the effort goes:

> **The congestion in this design is not in the layer assignment.**

A different assignment does not fit. The design's netlist and its clock
tree put more demand on the metal stack than the stack can carry, and the
lever is upstream of the router. That is the same conclusion the measured
data pointed at when `SYNTH_STRATEGY = AREA 0` replaced `DELAY 4` and cut
the netlist from 45,470 cells to 28,420 — the input to the router, not the
router.

## What this is NOT

- **Not a claim that the GPU router is useless.** It ran 55,135 nets
  through 64 iterations over four layers in under a minute on one GPU,
  and it produced a self-consistent plan with nothing unassigned. The
  machinery works.
- **Not a claim that the design cannot be routed.** It can — the released
  GDS was routed. This measurement is about one assignment strategy
  against one guide.
- **Not an LVS result, and not a signoff.** Nothing here closes a gate.

## Reproducing it

```bash
bash tools/gpu_plan_real_design.sh
```

The guide comes from the flow's own global-routing step:
`runs/wokwi/39-openroad-globalrouting/after_grt.guide`. The job is built
by `tools/build_guide_job.py`, which measures the demand in tracks from
the guide's geometry and the PDK's pitch — and which refuses a capacity
list that does not cover every layer the guide uses, because a shorter
list silently shifts the capacities onto the wrong layers.
