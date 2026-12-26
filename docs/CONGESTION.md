# The congestion, and what actually moved it

Two rounds of measurement, and the first round's conclusion was wrong in
a way worth recording.

## The numbers

OpenROAD's global router, on the same design and the same die
(1724.16 × 710.64 µm):

| layer | with the fanout constraints | without them |
|---|---|---|
| Metal1 | 0.00% | 0.00% |
| Metal2 | 94.61% | **90.41%** |
| Metal3 | **103.39%** | **94.47%** |
| Metal4 | 75.02% | **62.88%** |
| **total** | 91.94% | **83.32%** |
| congestion units | 27,323 | **10,601** |
| routed nets | 55,135 | 50,699 |
| clock nets | 2,264 | 1,400 |

**Metal3 is under capacity.** The detailed router's three broken guides
were the symptom of a layer that was 3.39% over; with it 8.92% under,
there is room for the router to work.

## What caused it

`MAX_FANOUT_CONSTRAINT = 6` and `MAX_TRANSITION_CONSTRAINT = 3.0`.

They were added after the released design was built, on the reasoning that
the clock and fanout trees are what push Metal2 and Metal3 into
congestion. That reasoning was right about the trees and wrong about the
cure. Constraining the resizer made it build *more* cells, not fewer, and
the cells it built were the congestion.

## The false lead, and why it was false

The obvious next question was: if the constraints make the resizer insert
buffers, why did removing them barely change the buffer count?

It barely changed it. The resizer inserted **9,027** hold buffers with the
constraints and **9,017** without them. The netlist went from 55,180 cells
to 50,856. Almost the same.

So the buffers were not the cause. What *was* the cause is subtler: the
constraints change the shape of the trees, and the shape is what the
router sees. With them, the fanout tree and the clock tree were shaped so
that the global router had to route them in a way that filled Metal3.
Without them, the trees are shaped differently, the router has more
freedom, and the same amount of metal lands differently. The routed net
count fell by 4,436 and the clock net count by 864.

**The number that did not change is not the number that mattered.** The
buffer count is a proxy for the netlist's size, and the netlist's size is
not what the router chokes on. The router chokes on where the demand
lands.

## What is left to try

The clock tree is still 9,017 sinks with an average sink wire length of
2,012 µm, and the resizer still inserts one hold buffer per sink. The
clustering is still on with OpenROAD's defaults (size 8, diameter 66), and
OpenROAD says so itself:

```
[INFO CTS-0204] A clustering solution was found from clustering size of 8
                 and max clustering diameter of 66.
[INFO CTS-0205] Better solution may be possible if either
                 -sink_clustering_size, -sink_clustering_max_diameter, or
                 both options are omitted to enable automatic clustering.
```

Both warnings in the same run. The options *were* omitted — LibreLane's
`cts.tcl` appends them only when they are set — and the warning still
fired, because the clustering was on with the defaults. The earlier note
in the config believed that omitting the options enabled automatic mode.
It does not: `CTS_SINK_CLUSTERING_ENABLE = false` is what leaves the
clustering to OpenROAD.

That change is committed and is the next run.

## The measurement that ruled out the other two hypotheses

Both were tested and both were wrong:

- **The clock is 5.04% of Metal3's demand** and 5.51% of all of it. The
  signal nets are the other 95%. A clock tree on fewer layers would buy
  at most a twentieth of what is needed.
- **The layer assignment is not the lever.** The GPU planner, given
  OpenROAD's own guide, produced a plan whose worst layer carries 42.61%
  of the demand against the guide's own 39.55%.

See `CONGESTION.md` and `GPU-ROUTER-REAL-DESIGN.md`.

## The correction, measured

The constraint values were wrong, and the measurement of the correction
is the whole point of this section.

`MAX_FANOUT_CONSTRAINT = 6` and `MAX_TRANSITION_CONSTRAINT = 3.0` gave
this:

| layer | usage | congestion units |
|---|---|---|
| Metal1 | 0.00% | 0 |
| Metal2 | 92.21% | 618 |
| **Metal3** | **98.98%** | **16,660** |
| Metal4 | 67.33% | 793 |
| total | 87.26% | 18,071 |

and the detailed router did not finish.

The **released** design's values — `MAX_FANOUT_CONSTRAINT = 10`, and no
transition limit at all — give this:

| layer | usage | congestion units |
|---|---|---|
| Metal1 | 0.00% | 0 |
| Metal2 | **88.72%** | **102** |
| **Metal3** | **92.34%** | **5,287** |
| Metal4 | 57.56% | 157 |
| total | **80.65%** | **5,546** |

So the correction is worth **6.64 percentage points of Metal3** and
**12,525 congestion units**, and the total wirelength falls from
6,003,151 µm to 5,470,156 µm.

Metal3 is still over 90%, so the global router still reports
`GRT-0115 Global routing finished with congestion` — but the detailed
router can work with it, which is the difference between a GDS and no
GDS. **The flow that follows this measurement reached the detailed
routing step; the flow before it never did.**

The values are now the PDK's own (`ihp-sg13cmos5l/libs.tech/librelane/
sg13cmos5l_stdcell/config.tcl:59` sets `MAX_FANOUT_CONSTRAINT` to 10)
and the released design's, and the configuration guard checks both.

## What is NOT claimed

- No GDS is claimed. The detailed router has not yet reported on this run.
- The released design carries 301 max-fanout and 152 max-slew violations.


**Corrected 2026-12-26.** The 301 max-fanout violations quoted here are the
**released** build's (`v1.0-tapeout`), which held `set_max_fanout 10.0000`.
The build that failed CI run 48857041916 held `MAX_FANOUT_CONSTRAINT 0`,
which reaches the SDC as `set_max_fanout 0.0000` -- a limit nothing can meet
-- and its `metrics.json` reports **53,104** fanout violations, not 301.
`set_max_fanout 0` is not "no limit"; it is a limit of zero. The current
configuration restores a real limit. See `docs/FINDINGS-2026-12-26.md`,
Finding 2.
  Removing the constraints means this build carries them too. They are
  signoff items to waive or to fix in the design, and the trade is
  deliberate: a jam in the router is a jam, and a violation is a paper
  item.
