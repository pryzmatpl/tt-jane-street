# Where the congestion actually is

The design jams at global routing: Metal3 at 103.39%, and the detailed
router then dies with `DRT-0218 Guide is not connected to design`. Two
hypotheses were worth testing, because each points at a different lever:

1. **The clock tree is eating the metal.** The clock has 8,905 sinks and
   an average sink wire length of 2,116 µm — the clock spans the die more
   than twice over, and it is routed on the same layers as everything else.
   If it were a fifth of Metal3, a clock tree on fewer layers would
   relieve it.
2. **The layer assignment is wrong.** OpenROAD's global router chose the
   layers; a better choice would fit. This is what the GPU router exists
   to answer.

**Both are wrong, and both were measured.**

## The clock is 5% of it

Measured from OpenROAD's own `after_grt.guide` — the router's decision
record, 55,135 nets with the layers it chose and the box each segment
occupies. Each segment's extent divided by the layer's pitch (0.48 µm for
all four metals, from the PDK's own LEF) gives the tracks it occupies.

| layer | clock tracks | clock share | signal tracks | total |
|---|---|---|---|---|
| Metal1 | 192,888 | 7.64% | 2,333,430 | 2,526,318 |
| Metal2 | 555,358 | 7.07% | 7,299,101 | 7,854,459 |
| Metal3 | 336,776 | **5.04%** | 6,346,194 | 6,682,970 |
| Metal4 | 9,106 | 0.33% | 2,786,451 | 2,795,558 |

**The clock is 5.51% of all the demand and 5.04% of Metal3's.** The signal
nets are 95% of it.

So a clock tree on fewer layers would buy at most a twentieth of what is
needed, and Metal4 — the layer with the headroom — is where the clock
already is not: it carries only 0.33% of the clock. The clock tree is
not the lever.

The clock net count is exact: 2,263 clock nets, matching the CTS step's
own "Created 2263 clock nets". The guide writer renumbers the *signal*
nets `_00000_` in the database itself, but it leaves the clock's names
alone, which is what identifies them.

## The assignment is not the lever either

The GPU planner, given the same guide, produced a plan whose worst layer
carries **42.61%** of the demand, against the guide's own **39.55%**. It
shifted demand off Metal2 and Metal3 — exactly what it was asked to do —
and piled it onto Metal4, which then became the congested layer.

See `GPU-ROUTER-REAL-DESIGN.md` for the full measurement, including why
OpenROAD's congestion report and the guide's geometry are different
quantities and cannot be added together.

## What is left

The demand is in the **signal nets**, and it is there because of the
netlist's connectivity and its size. The measured history of this design
points the same way: `SYNTH_STRATEGY = AREA 0` replacing `DELAY 4` cut the
netlist from 45,470 cells to 28,420 and took placement utilisation from
74.088% to 54.583%, and the design then closed. The lever was the input
to the router.

So the remaining options, in the order the evidence points at them:

| lever | what it would do | what it costs |
|---|---|---|
| a smaller netlist | fewer signal nets, less demand everywhere | a design change, not a flow change |
| `MAX_FANOUT_CONSTRAINT` | fewer long nets, shorter spans | more buffers, more cells |
| `PL_TARGET_DENSITY_PCT` | more room around the cells | a bigger die (the shuttle tile has a size limit) |
| `RT_MAX_LAYER` | a fifth layer | TopMetal1 is reserved for the chip-level power grid on this PDK, and the precheck rejects TopMetal1 shapes. Not available. |
| `MAX_TRANSITION_CONSTRAINT` | shorter, more uniform segments | more buffers |

**None of these is a GPU router question.** The GPU router's premise —
that a measured, parallel search over layer assignments would find a
better one — is answered for this design: it did not.

## Reproducing it

```bash
bash tools/measure_clock_demand.sh    # the clock's share of the demand
bash tools/gpu_plan_real_design.sh     # the plan against the guide's balance
```
