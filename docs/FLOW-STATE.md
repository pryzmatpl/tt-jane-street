# The flow's state, and what each run established

## The run that closed the congestion

`MAX_FANOUT_CONSTRAINT = 6` and `MAX_TRANSITION_CONSTRAINT = 3.0` removed
(commit `976d9f5`). The global router's report:

| layer | before | after |
|---|---|---|
| Metal1 | 0.00% | 0.00% |
| Metal2 | 94.61% | **90.41%** |
| Metal3 | **103.39%** | **94.47%** |
| Metal4 | 75.02% | **62.88%** |
| total | 91.94% | **83.32%** |
| congestion units | 27,323 | **10,601** |
| routed nets | 55,135 | 50,699 |
| clock nets | 2,264 | 1,400 |

Metal3 was three percent OVER capacity, and that is what broke the
detailed router three times.

### And then the detailed router did not converge

It WORKED -- which is the thing that had never happened -- but it worked
slowly. The first iteration ran for **73 minutes** without finishing, and
the flow's setting is `DRT_OPT_ITERS = 64`.

At that rate the run is days long. The released design's DRT converged in
21 iterations, which at this rate would be about a day. So the
configuration is *closer* and still not *there*.

**What was measured about why, and what was not:**

- NOT the clock tree's demand: it is 5.04% of Metal3's demand.
- NOT the layer assignment: the GPU planner's plan had a 42.61% worst
  layer against the guide's own 39.55%.
- NOT the netlist's size: the resizer inserted 9,017 hold buffers with
  the constraints and 9,027 without, and the netlist went 55,180 ->
  50,856 cells. Almost the same.

So it is the *shape* of the routing, and the shape is the clock tree's.

## The clock tree is the lever, after all -- but through the sinks

The clock tree has **9,017 sinks** and an average sink wire length of
**2,012 µm**: it spans the die more than twice over. The resizer inserts
one hold buffer per sink, so the clock's sinks generate 9,017 of the
cells that carry the demand.

And the clustering is still on with OpenROAD's defaults:

```
[INFO CTS-0204] A clustering solution was found from clustering size of 8
                 and max clustering diameter of 66.
[INFO CTS-0205] Better solution may be possible if either
                 -sink_clustering_size, -sink_clustering_max_diameter, or
                 both options are omitted to enable automatic clustering.
```

Both warnings in the same run. The options *were* omitted -- LibreLane's
`cts.tcl` appends them only when they are set -- and the warning still
fired, because the clustering was ON with the defaults. The earlier
config note believed that omitting the options enabled automatic mode.
It does not. `CTS_SINK_CLUSTERING_ENABLE = false` is what leaves the
clustering to OpenROAD.

Commit `80604e5`. That run is in flight.

## The run that is in flight

`CTS_SINK_CLUSTERING_ENABLE = false`, everything else as the run that
closed the congestion. What it will show:

- the CTS's sink count and average sink wire length, against 9,017 and
  2,012 µm;
- whether OpenROAD stops reporting a clustering solution at all;
- the global router's congestion, against 83.32% total and 94.47% on
  Metal3;
- and whether the detailed router converges.

## The run that failed, and why it was worth running

The first run with the clustering still on reached detailed routing and
the router *worked* -- for 73 minutes on its first iteration. Every
previous run died at that step in about two minutes, with

```
[ERROR DRT-0218] Guide is not connected to design for net net4456
```

So the step that broke three times now runs. That is the difference
between "the flow jams" and "the flow is slow", and the second one has a
lever.

## What is NOT claimed

- **No GDS.** The detailed router has not converged on any run so far.
- **No LVS result.** The comparison is running; it has not reported.
- The fanout and slew violations are back: this build carries 301
  max-fanout and 152 max-slew violations, as the released design does.
  They are signoff items, and the trade is deliberate.

  **Corrected 2026-12-26:** the 301 figure is the RELEASED build's. The
  build that failed CI run 48857041916 carried `MAX_FANOUT_CONSTRAINT 0`,
  which reaches the SDC as `set_max_fanout 0.0000` -- a limit nothing can
  meet -- and its metrics report **53,104** fanout violations. See
  `docs/FINDINGS-2026-12-26.md`, Finding 2.
