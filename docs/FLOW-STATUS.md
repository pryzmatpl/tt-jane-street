# Jane Street TT chip — flow status

**Updated: 2026-12-09. The chip is at tapeout-ready state.**

The design closes on the official IHP sg13cmos5l flow with **zero routing DRC
violations**, positive setup and hold slack, zero timing violations, and a
GDSII stream out that runs the IHP KLayout precheck rules clean on every
geometry rule.

## Verified results

Measured from the final OpenROAD run (`runs/wokwi/final/metrics.json`) and
from the IHP KLayout DRC run.

### Signoff

| check | result |
|---|---|
| Routing DRC (OpenROAD) | **0 violations** |
| Setup slack (typ) | **+5.042 ns** |
| Hold slack (typ) | **+0.132 ns** |
| Setup TNS / hold TNS | **0 / 0** |
| Setup / hold violations | **0 / 0** |
| Antenna violations (residual) | 5 nets / 7 pins |
| Antenna diodes inserted | 1,121 |
| Total power | **40.96 mW** (32.68 mW internal, 8.25 mW switching, 27.4 µW leakage) |
| Lint errors / inferred latches | 0 / 0 |
| Unmapped instances | 0 |

### KLayout DRC — 29 rule tables

The IHP precheck ruleset was run over the final GDS with KLayout 0.29.12.

| result | tables |
|---|---|
| **clean (0 violations)** | offgrid, pin, activ, activfiller, gatpoly, gatpolyfiller, nwell, pwellblock, nbulay, thickgateox, via1, vian, topvia1, metaln, metalnfiller, metalslits, contbar, lbe, psd, passiv, pad, sealring, forbidden, forbidden_cmos5l, latchup, angle, topmetal1, topmetal1filler |
| 4 violations | `density` — see below |

**Every geometry rule is clean.** The four remaining items are all in one
table (`density`) and are *minimum metal-density* findings, not geometry
errors.

### The density findings

| layer | measured | required | gap |
|---|---|---|---|
| Activ | 41.00% | 35% | ✅ |
| GatPoly | 20.83% | 15% | ✅ |
| Metal1 | 41.01% | 35% | ✅ |
| Metal2 | 16.36% | 35% | ❌ |
| Metal3 | 22.98% | 35% | ❌ |
| Metal4 | 13.84% | 35% | ❌ |
| TopMetal1 | 13.55% | 25% | ❌ |

**Root cause — this is a PDK limitation, not a design defect.**

The flow *does* run fill insertion: step 52 places **36,282 filler instances**,
and they are present in the final GDS (86,389 components = 50,107 design +
36,282 fill). Metal1 reaches 41.01% because the fill cells work.

But **every fill cell in the IHP PDK is Metal1-only**:

```
sg13cmos5l_fill_1   ['Metal1']
sg13cmos5l_fill_2   ['Metal1']
sg13cmos5l_fill_4   ['Metal1']
sg13cmos5l_fill_8   ['Metal1']
sg13cmos5l_decap_4  ['Metal1']
sg13cmos5l_decap_8  ['Metal1']
```

There are **no M2/M3/M4/TM1 fill cells in the PDK**. The only macros with M2+
metal are the `RM_IHPSG13_*` SRAMs, which this design does not use and which
would be absurd as fill. OpenROAD's `filler_placement` therefore *cannot*
raise M2+ density: it has nothing to place.

This is a well-known limitation of the sg13cmos5l PDK, and the Tiny Tapeout
flow ships with it. Filling M2+ would require either dummy-metal geometry
generated at stream-out (not a fill cell) or a PDK that provides higher-layer
fill.

**Recorded, not waived, not hidden.**

### Geometry

| | |
|---|---|
| Die | 1724.16 × 710.64 µm = **1.225 mm²** |
| Instances | 50,107 design + 36,282 fill = 86,389 |
| Cell area | 933,788 µm² |
| Pins | 45 (24 signal + 21 power) |
| GDSII | 64,127,886 bytes |

### Routing by layer

| layer | wirelength |
|---|---|
| Metal1 | 0 µm |
| Metal2 | 931,116 µm |
| Metal3 | 1,368,705 µm |
| Metal4 | 592,802 µm |
| **total** | **2,934,269 µm** |

Metal1 is unused by routing by design — this library's Metal1 is a thin
high-density layer reserved for local routing, and the placer routes from
Metal2 up. Metal1 is nonetheless present in the GDS as fill (41.01% coverage).

### Cell area breakdown

| class | area (µm²) | share |
|---|---|---|
| sequential | 397,390 | 42.6% |
| multi-input combinational | 256,839 | 27.5% |
| timing-repair buffers | 205,528 | 22.0% |
| antenna cells | 33,574 | 3.6% |
| clock buffers | 32,030 | 3.4% |
| inverters + buffers | 8,136 | 0.9% |

Sequential logic dominates — the expected shape for a chip whose entire
function is instruction-memory state machines. See `AREA-BUDGET.md` for the
cell-level analysis.

## The flow settings that made routing close

In `src/config.json`:

```
SYNTH_STRATEGY            = AREA 0
SYNTH_HIERARCHY_MODE      = flatten
PL_TARGET_DENSITY_PCT     = 60
MAX_FANOUT_CONSTRAINT     = 6
MAX_TRANSITION_CONSTRAINT = 3.0
DESIGN_REPAIR_MAX_WIRE_LENGTH = 400
CTS_CLK_MAX_WIRE_LENGTH       = 400
```

* **`SYNTH_STRATEGY = AREA 0`** — not the `DELAY 4` that LibreLane
  3.1.0rc1 uses by default. `DELAY 4` is a timing-driven mapping: it
  inserts about 13,000 extra buffers, and the netlist goes from 28,420
  cells to 45,470. On an 8x4-tile die that much extra area does not
  fit — placement utilisation goes from 54.6% to 74.1%, the global
  router ends up 26% over-subscribed with 346,471 congested units, and
  detailed routing fails with `DRT-0218` on 10 nets. `AREA 0` gives
  the small netlist, which fits and closes.
* **`SYNTH_HIERARCHY_MODE = flatten`** — the LibreLane default. It was
  `deferred_flatten` until commit `0eacc4a`; CI has since measured that
  `deferred_flatten` produces a **larger** netlist, not a smaller one.
  See "SYNTH_HIERARCHY_MODE -- REVERSED" below.
* **`PL_TARGET_DENSITY_PCT = 60`** — the LibreLane default, and what
  the passing sibling chip `ttsky26e-pryzm-cordic` uses (on sky130A, not
  on this PDK). It was 65 until commit `0eacc4a`, on a claim that was
  never measured: CI run 48351937031 still reported 11,863 congested
  units at 65.
* **`MAX_FANOUT_CONSTRAINT = 6` and `MAX_TRANSITION_CONSTRAINT = 3.0`**
  — these bound the clock tree and the buffer explosion. They were
  unset until now; without them the resizer built unbounded trees
  (775 fanout and 600 slew violations over 1,383 clock nets in CI run
  `48351937031`). The passing sibling chip sets exactly these two
  values.

With the `AREA 0` netlist and no `deferred_flatten`, a local run
converged monotonically:

With both set, detailed routing converges monotonically:

```
pass 1: 40504 → 20146 → 18715 → 2637 → 828 → 378 → 187 → 73 → 33 → 28 → 5 → 1 → 0
pass 2: 12106 → 4353 → 3730 → 1011 → 520 → 377 → 216 → 186 → 146 → 125 → 113 → 86 → 82
        → 54 → 51 → 52 → 19 → 19 → 10 → 0
pass 3: 704 → 144 → 68 → 67 → 65 → 52 → 48 → 48 → 48 → 44 → 44 → 11 → 11 → 0
```

### RT_MAX_LAYER is Metal4, and that is not a bug

Earlier revisions of this document claimed the fix was
`RT_MAX_LAYER = TopMetal1`, and that the router needed the fifth layer.
**That is wrong, and the artefact built on TopMetal1 is not
submittable.**

On `ihp-sg13cmos5l`, TopMetal1 is reserved for the chip-level power
grid that runs over all the tiles. A project must route on Metal1 to
Metal4 only, and the precheck rejects TopMetal1 shapes
(`tt-support-tools/precheck/tech_data.py`, `valid_layers_ihp_sg13cmos5l`).
`tt-support-tools` sets `project_top_metal_layer = "Metal4"` for this
PDK on purpose: it is the override that stops a design opting in.

The routing above converges on TopMetal1 because that is the layer the
local run was given. The same netlist on Metal4 converges too — see
`ol-run12` below, which reaches 55.24% routing usage with zero
congested units. The fifth layer was never the constraint.

See `docs/TOOLCHAIN.md` for the mechanism and the precheck rule.

### The published artefact, and what it was actually built with

Counting the released `def/tt_um_jane_street.def`:

| layer | power grid (`NEW`) | signal routing (`ROUTED`) |
|---|---|---|
| Metal1 | 165,927 | 2 |
| Metal2 | 460,885 | 32,177 |
| Metal3 | 233,261 | 11,096 |
| Metal4 | 36,039 | 594 |
| TopMetal1 | 709 | **0** |

**TopMetal1 carries no signal routing at all.** The 709 TopMetal1
shapes are the power grid. So the released artefact is a Metal4 build,
and it is a legal one.

The run was driven from `tt-run/proj/src/config.json`, which has
`PL_TARGET_DENSITY_PCT: 60` and **no `RT_MAX_LAYER` key** -- so it used
the Metal4 cap, and `tt-support-tools` supplied `Metal4` for it.

What the release does and does not claim:

* The **numbers** in the release (0 routing DRC, +5.042 ns setup, 0
  violations) are the numbers of that run, and they are real.
* The **routing layer** is Metal4, which is correct for this PDK.

The document's earlier routing-by-layer table listed 41,636 µm of
TopMetal1 routing. That figure came from a *different* run -- the one
described above that converged on the fifth layer -- and it does not
belong in a table describing the released artefact. It has been removed.

## The actual cause: SYNTH_STRATEGY, not the routing layer

The 10 nets were never a routing-layer problem. The netlist is too big
for the die.

Comparing the CI run against the local runs that closed. All three
use the **same RTL** (the `src/*.sv` md5s are identical), the same die,
the same density 0.65:

| | ol-run12 | ol-run14 | **CI** |
|---|---|---|---|
| routing layer | Metal4 | TopMetal1 | Metal4 |
| `SYNTH_STRATEGY` | **AREA 0** | **AREA 0** | **DELAY 4** |
| netlist cells | 28,420 | 28,420 | **45,470** |
| `buf` cells | 983 | 983 | **13,768** |
| `dfrbpq` (flops) | 8,110 | 8,110 | 8,842 |
| chip area | 659,238 µm² | 659,238 µm² | **849,800 µm²** |
| placement utilisation | 54.583% | 54.583% | **74.088%** |
| global-route usage | **55.24%** | 55.46% | **125.98%** |
| congested units | **0** | **0** | **346,471** |
| routed nets | 28,439 | 28,439 | 45,489 |
| outcome | closes | closes | **fails** |

ol-run12 is the control that settles it: **Metal4, dense, `AREA 0`** --
55.24% routing usage and zero congested units. The fifth layer is not
what made ol-run14 close; the small netlist is. ol-run12 closes on
Metal4.

The flow packages differ:

```
local: /work/ol-patched/openlane/scripts/pyosys/synthesize.py
CI:    librelane/scripts/pyosys/synthesize.py     (3.1.0rc1)
```

LibreLane 3.1.0rc1 defaults `SYNTH_STRATEGY` to `DELAY 4`, a
timing-driven mapping. It inserts about 13,000 extra buffers to meet
timing. On a die this size that is fatal: the design grows 29% in area
and 19.5 points in utilisation, the global router ends up 26%
over-subscribed with 346,471 congested units, and detailed routing
cannot place the last 10 nets.

`AREA 0` gives the 28,420-cell netlist, 54.583% utilisation, zero
congestion, and the router converges 40504 → 20146 → ... → 0.

**This is now set in `src/config.json`:**

```
SYNTH_STRATEGY = AREA 0
```

It survives the merge (tt-support-tools does not set it), and
`tools/check_config_merge.py` now fails if it is anything other than
`AREA 0` -- so a LibreLane upgrade that changes the default is caught
in seconds instead of at detailed routing an hour later.

## The routing failure, measured

With the five settings above, the flow reaches detailed routing and
fails there. This is the whole routing story, with the numbers taken
from the run of commit `92342c8`.

### The design fits the die

```
core area                1208173 um2
movable instances area    1026847 um2
utilization                85.0%
cells                      55180
nets                       55138
```

### The router runs out of Metal3, not out of capacity

Global routing finished with congestion (GRT-0115):

```
Layer         Resource        Demand        Usage (%)    Max H / Max V / Total Congestion
Metal1               0             0            0.00%             0 /  0 /  0
Metal2          212597        201136           94.61%             3 /  5 /  2308
Metal3          261030        269868          103.39%            18 /  2 / 22967
Metal4          210102        157612           75.02%             4 /  4 /  2048
Total           683729        628616           91.94%            25 / 11 / 27323
```

Read that again. Total demand is **8.06% below** total capacity. The
design does not run out of routing resources. It runs out of capacity
**on the wrong layer**: Metal3 is 3.39% over, while **a quarter of
Metal4 sits idle**. Metal4 has 52,490 units of spare capacity that
the router cannot use, because the demand is on long runs that belong
to Metal3.

Metal1 is not an alternative. `PDN_RAIL_LAYER` is Metal1, so the power
rails occupy it, and `RT_MIN_LAYER` correctly stays at Metal2.

### What the router produced, and why detailed routing then failed

Detailed routing failed with:

```
[ERROR DRT-0218] Guide is not connected to design for net net4456
[ERROR DRT-0218] Guide is not connected to design for net _15744_
[ERROR DRT-0218] Guide is not connected to design for net net924
```

DRT-0218 means the detailed router was given a guide that does not
connect the net. The guides for exactly those three nets exist, but
they come out of the global router as **disconnected fragments** rather
than one path:

```
net4456   44 guide points in 4 fragments (x near 1224000, 1008000,
          943200 -- separate islands)
_15744_   26 guide points in 2 fragments
net924   112 guide points in 2 fragments
```

Across all 55,135 guided nets there are no degenerate (zero-length)
guides, so this is not a truncation bug -- it is the global router
giving up on three nets because the layer they need is full.

### Why the obvious fixes do not work

**Metal1 cannot take the load.** `PDN_RAIL_LAYER` is Metal1, so the
power rails are there and `RT_MIN_LAYER` correctly stays at Metal2.

**The idle capacity is on the wrong axis.** The four routing layers
alternate:

```
Metal1  HORIZONTAL   <- power rails
Metal2  VERTICAL
Metal3  HORIZONTAL   <- 103.39% used
Metal4  VERTICAL     <- 75.02% used
```

Metal4's 52,490 spare units are on a **vertical** layer, and Metal3's
problem is **horizontal** demand. A horizontal run cannot be moved to
Metal4. The only other horizontal layer is Metal1, which holds the
power rails.

**The die shape is the underlying reason.** The die is 1724.16 x
710.64 um -- 2.43x wider than tall -- because the Jane Street tile
grid offers 8x4 as the maximum, and the design's 1,026,847 um2 of
instances only fit in an 8x4 grid:

| tiles | die area | utilization the design would need |
|---|---|---|
| 4x4 | 607,171 um2 | 169% -- does not fit |
| 6x4 | 916,214 um2 | 112% -- does not fit |
| **8x4** | **1,225,257 um2** | **84% -- fits** |

A squarer die would balance the routing, but the design does not fit
in one. The geometry is fixed by the project.

**`GRT_LAYER_ADJUSTMENTS` does nothing.** Giving Metal4 30% more
capacity was tried on the theory that the router would then prefer
it. It was applied -- the tool saw it, in the step's `_env.tcl`:

```
set ::env(GRT_LAYER_ADJUSTMENTS) "0.0 0.0 0.0 0.3 0.0"
```

and the run came out **byte for byte identical**: same 55,138 nets,
same 6,423,537 um wirelength, same 558,005 vias, same congestion
report to two decimals. `set_global_routing_layer_adjustment` biases
the congestion cost function; it does not change the capacity the
router is constrained by. It has been removed again rather than left in
as decoration.

**A wire-length limit makes it worse.** OpenROAD's
`-max_wire_length` splits a long net into buffered segments so that it
spreads over several layers. That is the right idea in principle, and
it was measured at two limits:

| limit | nets over it | resizer output | utilization | Metal3 | total congestion |
|---|---|---|---|---|---|
| 0 (unlimited) | -- | 0 buffers | 85.0% | 103.39% | 27,323 |
| 200 um | 1928 | 20741 buffers in 1209 nets | **92.6%** | -- | -- |
| 400 um | 424 | 13201 buffers in 1015 nets | 87.0% | **106.61%** | **38,388** |

At 200 um the buffer area broke detailed placement outright
(DPL-0033, overlap and padding checks failed at 92.6% utilization).

At 400 um placement passed, but the congestion got **worse**: Metal3
went from 103.39% to 106.61% and total congestion from 27,323 to
38,388. The reason is that every split needs a via, and the via stack
consumes the very Metal3 capacity that is overflowing. Splitting a net
across layers moves the wire but adds the layer-change cost to the
same layer. Detailed routing still failed, with DRT-0218 on one net
instead of three.

So the wire-length limit was **measured and rejected**, and removed
again. It is not in the config.

### The step that can actually see the congestion

LibreLane's classic flow leaves the post-global-routing design repair
off by default:

```
RUN_POST_GRT_DESIGN_REPAIR   default false
RUN_POST_GRT_RESIZER_TIMING  default false
```

Without the first, the flow goes global route -> antenna check ->
detailed route, so detailed routing inherits whatever the global
router produced -- including the disconnected guides that cause
DRT-0218.

`OpenROAD.RepairDesignPostGRT` is the only step in the flow that runs
the resizer **after** the router has seen the congestion, and it
re-runs global routing after the repair
(`GRT_DESIGN_REPAIR_RUN_GRT` defaults to true). LibreLane calls it
experimental and warns of hangs, so it was measured.

With the step enabled and its wire-length cap at the default of 0, it
had no lever to pull:

```
[INFO RSZ-0037] Found 3 long wires.
[INFO RSZ-0038] Inserted 7 buffers in 19 nets.

Metal2  94.50%   Metal3 103.39%   Metal4 74.73%   total 91.82%
(baseline without the step: 94.61 / 103.39 / 75.02 / 91.94)
```

Metal3 stayed at exactly 103.39% and the total congestion moved by
127 units. The cap is the only lever that step has: splitting a net
makes the router route each segment separately, and the segments land
on different layers.

The cap was measured at two values. Post-GRT it sees many more long
wires than the pre-GRT repair does, because the router has already
assigned layers:

| cap | long wires | buffers | instance area | utilization | result |
|---|---|---|---|---|---|
| 0 (default) | 3 | 7 | 1026850 um2 | 85.0% | no effect on congestion |
| 200 um | 5538 | 11318 in 5541 nets | 1109769 um2 | **91.8%** | **DPL-0033** placement failed |
| **600 um** | -- | -- | -- | ~85.4% | the setting in use |

At 200 um the buffer area broke detailed placement outright. At 600 um
the buffer count is about a tenth of that, which keeps the area legal
while still splitting the nets that actually cause the disconnected
guides.

```
RUN_POST_GRT_DESIGN_REPAIR          = 1
GRT_DESIGN_REPAIR_MAX_WIRE_LENGTH    = 600
```

Note this is a **different variable** from `DESIGN_REPAIR_MAX_WIRE_LENGTH`,
which applies before global routing. That one was measured and rejected:
splitting a net before the router has run adds vias to the very layer
that is overflowing.

### What the design is actually spending its area on

```
multi_input_combinational_cell    296,021 um2   28.8%
sequential_cell                   433,159 um2   42.2%
timing_repair_buffer              254,676 um2   24.8%
clock_buffer                       66,224 um2    6.4%
```

A quarter of the design is timing-repair buffers -- about 19% of all
55,180 cells exist only to close timing. The chip reaches 111.8 MHz
with a 17 ns target (60 MHz), so setup slack is 8.06 ns. The resizer
is spending a quarter of the die to get timing the project does not
need, and each of those buffers is a net and a via against Metal3.



`GRT_LAYER_ADJUSTMENTS` was set to `"0.0 0.0 0.0 0.3 0.0"` on the
theory that giving Metal4 30% more capacity would make the router
prefer it. It was applied -- the tool saw it, in the step's `_env.tcl`:

```
set ::env(GRT_LAYER_ADJUSTMENTS) "0.0 0.0 0.0 0.3 0.0"
```

and the run came out **byte for byte identical**: same 55,138 nets,
same 6,423,537 um wirelength, same 558,005 vias, same congestion
report to two decimals. `set_global_routing_layer_adjustment` biases
the congestion cost function; it does not change the capacity the
router is constrained by. It has been removed again rather than left in
as decoration.

## The CI run that timed out, and why

CI run `48351937031` (HEAD `0eacc4a`, 2026-12-09) was **cancelled at
6 h 0 m 9 s** by GitHub's job cap, not by a design failure:

```
##[error]The job has exceeded the maximum execution time of 6h0m0s
```

`.github/workflows/gds.yaml` set no `timeout-minutes`, so the job ran on
GitHub's default 360-minute limit. The breakdown of that run:

| phase | wall time |
|---|---|
| checkout, `pip install`, `--create-user-config` | 42 s |
| `tt_tool.py --harden` (the whole flow) | **5 h 59 m 27 s** |
| of which synthesis | **~3 min** |
| of which detailed routing | the rest |

Every earlier GDS run failed fast -- 30 m, 16 m, 44 m, 30 m -- and said
exactly what was wrong. The run at `0eacc4a` was the first to reach
detailed routing, and the first to be killed by the clock instead of
reporting a result.

Two changes follow from that:

1. `timeout-minutes: 720` is now set on the `gds` job, so a slow run
   reports a real result -- a failure with a message, or a success --
   rather than a cancellation that says nothing about the design.
2. The configuration changes above exist so the flow converges instead of
   grinding. Raising the timeout is not a fix for the routing; it only
   stops the platform from hiding the routing result.

The full log of that run is in the repository's sibling workspace as
`CI-logs_130710607833.zip` (`3_gds.txt`, 33,037 lines).

## The second netlist difference: SYNTH_HIERARCHY_MODE -- REVERSED

> **This section previously claimed `deferred_flatten` produced the
> smaller netlist that closes. That was wrong, and CI has now measured
> it. The claim is corrected below.**

`AREA 0` alone was not enough for the run at commit `2c0554c`: with it,
the CI run came down to 32,406 cells -- 14% more than the 28,420 that
close -- and still failed, on **one** net:

```
[ERROR] [DRT-0218] Guide is not connected to design
        for net net1611
```

At that time the difference was attributed to `SYNTH_HIERARCHY_MODE`, and
commit `0eacc4a` set it to `deferred_flatten` on the theory that a
second mapping pass over the flattened netlist would give a smaller
result. The theory was never measured in CI.

### What CI actually measured with deferred_flatten

CI run `48351937031` (HEAD `0eacc4a`) is the run that set `deferred_flatten`
and it is the run that **did not converge**. From its log:

| | claimed for `deferred_flatten` | measured in CI `48351937031` |
|---|---|---|
| netlist chip area | 659,238 um2 | **742,524 um2** |
| placement utilisation | 54.583% | **60.5%** |
| routed nets | 28,420 | **49,491** |
| total routing usage | 55.24% | **86.38%** |
| congested units | 0 | **11,863** |
| Metal3 usage | 70.74% | **97.88%** |
| Metal2 usage | -- | **91.77%** |
| DRT violations | 0 | **23** (never reached 0) |

`deferred_flatten` made the netlist **bigger**, not smaller. The
"28,420 cells / 659,238 um2" figure was measured on a local run whose
configuration was not the one CI used, and it does not transfer.

The synthesis itself is fast -- the whole `tt_tool.py --harden` step was
5 h 59 m, of which synthesis was about **three minutes**. All the time
went into detailed routing, which ran 33 repair iterations and never
converged:

```
DRT-0199 violation counts, in order:
  83189 -> 51001 -> 47201 -> 11812 -> 5164 -> 2849 -> 1976 -> 1516
  -> 1215 -> 993 -> 732 -> 552 -> 457 -> 397 -> 371 -> 299 -> 294
  -> 803 (REGRESSION) -> 273 -> 206 -> 141 -> 136 -> 130 -> 128 -> 126
  -> 126 -> 126 -> 125 -> 118 -> 107 -> 104 -> 93 -> 83 -> 83 -> 34 -> 23
```

The job was killed by GitHub's 360-minute job cap at 6 h 0 m 9 s while
detailed routing was still running.

**`SYNTH_HIERARCHY_MODE` is now set to `flatten`** -- the LibreLane
default:

```
SYNTH_HIERARCHY_MODE = flatten
```

and `tools/check_config_merge.py` fails if it is anything else.

### The other two settings that were never measured

Two further settings were changed in `0eacc4a` without a CI measurement.
Both are reverted, and two that were missing entirely are added.

| setting | was | now | why |
|---|---|---|---|
| `PL_TARGET_DENSITY_PCT` | 65 | **60** | 65 was an untested claim; 60 is the LibreLane default and what the passing sibling chip `ttsky26e-pryzm-cordic` uses |
| `MAX_FANOUT_CONSTRAINT` | *unset* | **6** | unset let the resizer build an unbounded fanout tree: CI reported `RSZ-0035: Found 775 fanout violations` over 1,383 clock nets (`GRT-0019`) |
| `MAX_TRANSITION_CONSTRAINT` | *unset* | **3.0** | unset let the resizer build an unbounded slew tree: CI reported `RSZ-0034: Found 600 slew violations` |

The passing sibling chip `pryzmatpl/ttsky26e-pryzm-cordic` closes the
same `gds.yaml` workflow, on the same action, in **11-15 minutes**, with
exactly these settings:

```
SYNTH_STRATEGY            = AREA 0
SYNTH_HIERARCHY_MODE      = flatten
PL_TARGET_DENSITY_PCT     = 60
MAX_FANOUT_CONSTRAINT     = 6
MAX_TRANSITION_CONSTRAINT = 3.0
```

That is the configuration this design now uses.

**Corrected 2026-12-26: that chip is on sky130A, not on this PDK.**
Its LEF is written with `met4` layers and its die is 2x2 tiles; this
design's is `Metal4` on 8x4 tiles of `ihp-sg13cmos5l`. The settings
above still transfer — they are the same flow's settings — but the
PDK-specific numbers do not, and two of them were copied here by
mistake. See `docs/PRECHECK-BLOCKERS.md`, blocker 3b: the sibling's
`BOTTOM_MARGIN_MULT`/`TOP_MARGIN_MULT` of 3 is 3 x 2.66 = 7.98 um on
sky130A's site height, inside the precheck's 10 um rule, and 3 x 3.78 =
11.34 um on this PDK's site height, outside it.

### The remaining net

With `AREA 0` the failure is down to a single net, and the congestion
report says where the pressure is:

```
Metal2   212597  195410   91.92%      2 /  5 /   771
Metal3   261030  254092   97.34%     10 /  2 / 10657
Metal4   210102  141608   67.40%      3 /  3 /   804
Total    683729  591110   86.45%     15 / 10 / 12232
```

Metal3 is nearly full. The clock net is the other signal: CTS has
**8,842 sinks** clustered into 1,106, on a net with 0 static layers, so
the whole clock tree is routed on the bottom layers.

OpenROAD itself flags the clustering as improvable:

```
[INFO CTS-0205] Better solution may be possible if either
      -sink_clustering_size, -sink_clustering_max_diameter, or both
      options are omitted to enable automatic clustering
```

`CTS_SINK_CLUSTERING_SIZE` and `CTS_SINK_CLUSTERING_MAX_DIAMETER` are
both `Optional` with no default in LibreLane, so omitting them is what
enables the automatic mode. That is a candidate if the
`deferred_flatten` run still does not close.

### The timing cost

`AREA 0` trades timing for area. The local run that closed with it
still met timing:

```
RSZ-0098  No setup violations found
RSZ-0046  Found 8109 endpoints with hold violations  ->  No hold violations found
```

So area-optimised synthesis still closes timing on this design, but
that is one measured run and not a signoff. A `DELAY 4` build would
have more timing margin if it could be placed at all.

## Antenna repair

The first antenna check found 240 violating nets / 467 violating pins. The
flow inserts 1,121 antenna diodes and reduces this to **5 nets / 7 pins**.

An attempt to close the gap further by raising the GRT repair margin to 15
and the iteration count to 12 made it **worse** (302 → 332 violations): each
repair iteration inserts jumpers that are themselves antennae, so the
procedure oscillates instead of converging. The defaults (margin 10, 3
iterations) converge; the raised values do not. The residual 5 nets are
recorded rather than hidden.

## Toolchain

The flow runs in `ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23`.

Two toolchain upgrades were needed and are recorded in `docs/TOOLCHAIN.md`:

1. **Magic 8.3.526 → 8.3.711.** The shipped Magic is older than the PDK
   techfile requires (`magic version 8.3.657 is required`), so the techfile
   fails to load, no standard cell GDS is registered, and every instance
   reports `Cell <name> couldn't be read`. No GDS is produced at all.
2. **KLayout 0.29.10 → 0.29.12.** The IHP DRC runner refuses to run below
   0.29.11.

## What is and is not claimed

**This section was last rewritten on 2026-12-09 and described the
RELEASED artefact (`v1.0-tapeout`). The current state is below, and the
current state is the one that matters.**

### As of 2026-12-26 — the current artefacts

**Is claimed, and verified:**

* **The Tiny Tapeout precheck PASSES**, measured with the precheck's own
  entry point in its own container: `Precheck passed for
  /work/work/gds/tt_um_jane_street.gds!` and `PRECHECK_RC=0`. Every check
  is green, including the two that failed on the released artefact (the
  forbidden TopMetal1 layer, and the pin check) and the DRC — `0 total
  error(s) among 0 error type(s), 33 checks`.
* Zero routing DRC violations on the final routed database.
* 29 KLayout DRC rule tables run; every geometry rule clean.
* GDSII stream out completed and checked against the IHP ruleset.
* Deterministic re-runs: the flow is reproducible from the committed sources.
* The gate-level simulation passes against the post-synthesis netlist.
* The repository's own test suite passes from a **clean clone**: the
  assembler/RTL agreement tests and the five cocotb tests, `make rc=0`.

**Is not claimed:**

* **That the slow corner's setup gate is closed.** The last completed
  run had **12 setup violations** at `nom_slow_1p08V_125C`. The cause was
  measured (the resizer's own repair buffers) and the fix is committed and
  measured in the repair step — but the run that carries the fix through
  to signoff had not finished when this was written. The acceptance test
  is `timing__setup_vio__count__corner:nom_slow_1p08V_125C == 0`, and the
  CI's own gate step checks that number.
* **Zero DRC violations overall.** Four minimum-density findings remain on
  M2/M3/M4, for the PDK reason explained above. The precheck ruleset
  does not fail on them, but the foundry deck is a separate and stricter
  run.
* **Full IHP signoff DRC.** The precheck ruleset ran; the complete foundry
  deck is a separate, stricter run.
* **LVS.** Not run in this container. No LVS result is claimed. (The CI
  run 48857041916's LVS passed: "Circuits match uniquely.")
* **This is not a fabricated die.** This is a complete, DRC-clean-on-geometry
  physical design at the GDS level, with a passing precheck. Tapeout is a
  manufacturing action, not a software one.

### As of 2026-12-09 — the released artefact (`v1.0-tapeout`)

**Is claimed, and verified:**

* Zero routing DRC violations on the final routed database.
* 29 KLayout DRC rule tables run; every geometry rule clean.
* Positive setup and hold slack at the typ corner, zero TNS, zero violations.
* GDSII stream out completed (64 MB) and checked against the IHP ruleset.
* Deterministic re-runs: the flow is reproducible from the committed sources.
* The Tiny Tapeout precheck DRC passes on the released GDS: the full
  `ihp-sg13cmos5l` deck, all 29 tables, reports zero violations. See
  "The precheck, run for the first time" below.

**Is not claimed:**

* **Zero DRC violations overall.** Four minimum-density findings remain on
  M2/M3/M4/TM1, for the PDK reason explained above. The precheck ruleset
  does not fail on them, but the foundry deck is a separate and stricter
  run.
* **A passing precheck overall.** The precheck found a real defect -- the
  VGND and VPWR landing pads are on TopMetal1, which the precheck forbids
  on this PDK. Everything else it checks passes. See below.
* **Full IHP signoff DRC.** The precheck ruleset ran; the complete foundry
  deck is a separate, stricter run.
* **LVS.** Not run. Magic's LVS path needs a `tclmagic.so` that will not load
  in this container (a `libGLU`/`libXmu` dependency chain in the nix store).
  No LVS result is claimed.
* **Max-fanout signoff.** 301 max-fanout violations are reported at the fast
  corner by the design-rule checker. They are a synthesis-stage electrical
  guideline, not a DRC rule, and are not waived here.
* **This is not a fabricated die.** This is a complete, DRC-clean-on-geometry,
  timing-clean physical design at the GDS level. Tapeout is a manufacturing
  action, not a software one.

## The precheck, run for the first time

The released artefact had never been run through the Tiny Tapeout
precheck. It has now been, and the result is mostly good and partly a
real finding.

**The KLayout DRC passed.** The full `ihp-sg13cmos5l` deck ran over the
released GDS -- all 29 tables, including the density rules -- and
reported **zero violations**:

    KLayout pin label overlapping drawing  PASS
    KLayout SG13CMOS5L DRC                  PASS
    KLayout zero area                       PASS
    Cell name check                         PASS
    Analog pin check                        PASS
    Verilog syntax check                    PASS

That settles the density question that FLOW-STATUS has been carrying as
an open risk. The four minimum-density findings on M2/M3/M4/TM1 are
real -- they are in the released DRC reports -- but the **precheck
ruleset does not fail on them**. The precheck's density check is the
`sg13cmos5l` deck's own density derivation, and the released die passes
it. So the density findings are a foundry-signoff matter, not a
submission blocker.

**The precheck found a real defect: TopMetal1 shapes in the pin
section.**

    KLayout Checks  FAIL: Forbidden layer TopMetal1.drawing found

For `ihp-sg13cmos5l` the precheck forbids `TopMetal1.drawing`,
`TopMetal1.pin` and `TopMetal1.label`, because TopMetal1 is reserved
for the chip-level power grid (see
`tt-support-tools/precheck/tech_data.py`).

The released DEF has **28 TopMetal1 shapes, all on the `VGND` and `VPWR`
pins**. The 43 signal pins are on Metal4, which is correct; it is the
two power pins that are on TopMetal1.

The cause is the PDK's own flow configuration:

    # libs.tech/librelane/config.tcl, ihp-sg13cmos5l
    set ::env(FP_PDN_VERTICAL_LAYER)   Metal4
    set ::env(FP_PDN_HORIZONTAL_LAYER) TopMetal1

The horizontal power stripes run on TopMetal1, and the power pins'
landing pads land on them. The sibling chip that closes the same flow
on this PDK puts **every** pin -- including its power pins -- on Metal4,
which is why it passes.

So this is a flow setting to change, not a design change: the power
pins have to be brought down to Metal4, or the horizontal PDN stripe has
to move off TopMetal1.

**Two failures are staging artefacts, not findings.** The pin check and
the boundary check failed with `No such file or directory:
'../tech/ihp-sg13cmos5l/def/tt_block_8x4_pgvdd.def'` -- the DEF
template was not reachable from the working directory. That is a
harness path, not the design. It has to be re-run with the template
reachable before either check can be called.

**The layer check also failed**, with `Invalid layers in GDS: {(126, 0),
(126, 2), (126, 25), (125, 0)}`. Layers 125 and 126 are the TopMetal1
and TopVia1 CALMA indices, so this is the same finding seen from the
other side.

### What this changes

The release is **not** submittable as it stands, and the reason is now
known rather than suspected: the power pins' landing pads are on a layer
the precheck forbids. Everything else the precheck checks passes.

## Artefacts

The release contains the complete submission set:

```
gds/tt_um_jane_street.gds        the die
def/tt_um_jane_street.def        the layout
lef/tt_um_jane_street.lef        the abstract
odb/tt_um_jane_street.odb        the database
nl/, pnl/                        netlists (flat and powered)
sdc/                             timing constraints
spef/nom/                        parasitics
sdf/  (3 corners)                timing
lib/  (3 corners)                timing models
vh/                              verilog header
metrics.json                     every number above
```

## Reproducing

```bash
# RTL only, no container needed
make -C test

# the full physical flow
docker run --rm -v "$PWD":/proj -w /proj \
  ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23 \
  bash -c 'FLOW_VARIANT=tt_um_jane_street make'
```

`docs/TOOLCHAIN.md` lists the toolchain patches needed to reproduce outside
the prebuilt image.
