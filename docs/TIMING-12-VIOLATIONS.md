# The 12 setup violations: the resizer's own buffers are the path

**Measured 2026-12-26 against the run that finished with 12 setup
violations at `nom_slow_1p08V_125C` (worst slack -1.3196 ns, fmax
54.59 MHz against the 58.8 MHz constraint).**

## The short version

The design's logic is fast enough. **The violating path is 46 cells of
which 30 are buffers the resizer inserted itself**, and those 30
buffers carry 10.3 ns of a 17 ns clock period.

| part of the path | cells | delay |
|---|---|---|
| **wire-length repair buffers** (`wire*`, `max_length*`) | **26** | **8.94 ns** |
| fanout repair buffers (`fanout*`) | 4 | 1.36 ns |
| clock tree | 5 | 1.35 ns |
| actual logic | 11 | 3.23 ns |

Measured on the path the flow reports as the violation — data arrival
19.784 ns against a required 18.464 ns, slack **-1.3196 ns**.

The logic is **3.23 ns** against a 17 ns budget. **The design's own
gates have more than four times the margin they need.** The violation
is made of the repair buffers: 10.29 ns of the 19.78 ns arrival is
buffer delay the resizer added itself.

## Which step, and the chain

The chain is visible by name in the STA report. The 26 wire-length
buffers on the violating path, in order:

```
wire15641 -> wire15640 -> wire15639 -> wire15638 -> wire15637
          -> wire15636 -> wire15635 -> wire15634 -> wire15633
          -> wire15632 -> max_length14322 -> wire12771
          -> wire8160  -> wire8159  -> wire8158  -> wire8157
          -> wire8156  -> wire8155  -> wire8154  -> wire8153
          -> wire8152  -> wire8151  -> wire8150  -> wire8149
          -> wire8148  -> wire8147
```

`wire*` and `max_length*` are the names OpenROAD gives the buffers
`repair_design` inserts to **shorten a long net**. The step that
inserts them is `41-openroad-repairdesignpostgrt`, whose own log says:

```
+ repair_design -verbose -max_wire_length 200.0 -slew_margin 10.0 -cap_margin 10.0
[INFO RSZ-0038] Inserted 11039 buffers in 4372 nets.
```

**11,039 buffers.** And the netlist confirms the shape of it:

| step | `wire*` buffers | `max_length*` buffers | `fanout*` buffers |
|---|---|---|---|
| 37 post-CTS resizer | 0 | 0 | 7,687 |
| **41 post-GRT repair** | **8,612** | **2,389** | 7,726 |
| 44 post-GRT resizer | 8,612 | 2,389 | 7,726 |

**The released, PASSING design has ZERO of them** — its netlist has
`max_length` = 0 and `wire` = 0, and it drives the same register
through a single buffer:

```
released:   (INTERCONNECT u_pio._49035_.Q hold8301.A (0.000:0.000:0.000))
```

One buffer, zero delay. The new design drives the same register through
a chain of them.

## Why the repair makes the timing WORSE

This is the part that is counter-intuitive, so it is worth being
precise about it.

The net that starts the critical path is `u_pio.g_engine[0].pc[5]`, the
program counter's bit 5. It is a **fanout-4** net to the instruction
memory's read mux. Measured from the global router's own guide, its
span is:

| net | span |
|---|---|
| `net4590` (the pc[5] net) | **936.0 µm** |
| `net4589` | 432.0 µm |
| `net3877` | 417.6 µm |
| `net3876` | 309.6 µm |
| `net4588` | 144.0 µm |

936 µm across a die that is 1,724 µm wide. The repair's job is to cut
that into pieces shorter than the 200 µm cap. **It succeeds.** The net
is cut into ~20 pieces of roughly 40 µm each.

And each piece is now driven through a `sg13cmos5l_buf_1` — a minimum
size buffer. Each contributes about **0.34 ns**. Twenty-six of them in
series is 8.94 ns, and with the fanout buffers and the clock tree the
path arrives at 19.78 ns against a 17 ns period.

**So the repair bought back wire length and paid for it in delay.** The
wire delay it removed was worth less than the buffer delay it added:

```
one 936 um net, ~0.7 ns of wire delay
   ->
twenty-six ~40 um nets, each through a buf_1, 8.94 ns of buffer delay
```

That is a bad trade, and it is why the path fails. The released
design's worst interconnect in the whole design is **0.73 ns** — the
long net was left long, and it cost almost nothing.

## Why the resizer did not fix it

The resizer ran on the slow corner and said so:

```
44-openroad-resizertimingpostgrt/openroad-resizertimingpostgrt.log:
+ repair_timing -verbose -setup -setup_margin 0.025 ...
[INFO RSZ-0098] No setup violations found
```

The corner is right — the log shows `define_corners
nom_slow_1p08V_125C`. But the resizer was reading a **stale**
timing state. The step before it (41) had inserted 11,039 buffers and
re-routed the design; the resizer at 44 then repaired timing against
parasitics estimated from the *global* route (`estimate_parasitics
-global_routing`), which underestimates a routed design. The final
signoff STA at step 57 uses the extracted SPEF and finds the violation
the resizer could not see.

**The flow has no resizer after detailed routing.** The step list is:

```
41-openroad-repairdesignpostgrt   <- inserts 11,039 buffers
44-openroad-resizertimingpostgrt   <- "No setup violations found"
46-openroad-detailedrouting        <- routes them, changing the parasitics
57-openroad-stapostpnr             <- first look with real parasitics
```

Between 44 and 57 the design is re-routed and its parasitics change,
and nothing re-checks setup. That is the structural gap.

## What is NOT claimed

- **It is not claimed that the 200 µm cap is the wrong number.** The cap
  was measured against the global router's own guide, and the
  distribution is what it says: p50 36.0 µm, p75 72.0, p90 266.4, p95
  417.6, p99 681.8, max 1,704.2 — 4,646 nets over 200 µm.
- **It is not claimed that `repair_design` is useless.** It is the only
  step that can see where the congestion actually is, and the flow
  needs it: without it the detailed router inherits the global
  router's broken guides and fails with `DRT-0218`.
- **It is not claimed that the fix is known.** The measurement says
  where the delay comes from. What has to be established next is
  whether the step can be bounded so it repairs the *congested* nets
  without building a 59-buffer chain on the *timing-critical* one.


## The fix was MEASURED, and it made the timing WORSE

This is the honest part, and it belongs next to the claim, not at the
end of the file.

The cap was changed from 200 µm to OpenROAD's own safe threshold of
4,671 µm, and the repair step's own log records what that did:

```
before:  [INFO RSZ-0038] Inserted 11039 buffers in 4372 nets.
after:   [INFO RSZ-0038] Inserted 39 buffers in 44 nets.
```

The wire-length repair buffers went from **8,612 to 1**, and the
`pc[5]` net stopped being a 26-deep chain. **All of that is real and
all of it is measured.**

And the setup result got **worse**:

| | cap 200 µm | cap 4,671 µm |
|---|---|---|
| setup violations, slow corner | **12** | **149** |
| worst setup slack | −1.3196 ns | **−5.8210 ns** |
| setup TNS | −13.55 ns | −283.49 ns |
| max-slew violations, slow corner | **0** | **393** |
| max-cap violations, slow corner | **0** | **80** |

### Why it got worse, and it is not a mystery

**The wire-length repair buffers were doing two jobs.** They were
splitting the long nets, *and* they were splitting them into pieces
short enough to have a legal slew. The design's nets are long —
`net4590` spans 712 µm even after the repair — and the fanout tree
buffers driving them are all `sg13cmos5l_buf_1`, the minimum size:

```
  7726 sg13cmos5l_buf_1      <- every fanout buffer, in both runs
```

A minimum-size buffer driving a 712 µm net has a **6.79 ns** output
slew, against the library's own limit:

```
default_max_transition : 2.5074;
```

With the wire buffers removed, 393 nets are over that limit, and the
slew on them is what eats the setup margin.

### So the 200 µm cap was doing something necessary, and the problem is
### elsewhere

The wire buffers cost 8.94 ns on the one path. The long nets cost
5.82 ns on the worst path *and* 393 slew violations. **Neither is
acceptable, and the right answer is neither cap** — it is to make the
nets shorter in the first place, so that the fanout tree does not need
either repair.

That is a design change, not a flow setting, and it is the next thing
to try.

### What IS established, and what is not

**Established, by measurement:**

* The 12 setup violations were made of the resizer's own buffers, and
  the wire-length repair inserted 11,039 of them.
* The repair bought nothing measurable in congestion (Metal3's
  congestion units went 5,287 → 5,245, slightly better).
* OpenROAD itself warns that a cap below 4,671 µm "increases wire
  delays" — and the measurement agrees that the 200 µm cap does.
* Removing the wire buffers makes the slew violations appear (0 → 393)
  and the setup violations worse (12 → 149).

**Not established:**

* That any particular cap value closes the slow corner. It does not:
  200 gives 12 violations, 4,671 gives 149.
* That the remaining path can be fixed by the flow alone. The evidence
  points at the design: 712 µm nets driven by minimum-size buffers are
  the root cause, and the *RELEASED* design did not have them, because
  it routed on **four** layers (Metal2, Metal3, Metal4, **TopMetal1**)
  and TopMetal1 is a forbidden layer on this PDK. The design now has
  three routing layers where the release had four, and the released
  design's +5.042 ns is therefore **not** a comparable measurement.


## The actual root cause: the nets are long because the die is wide and
## the design has only three routing layers

Everything above is a symptom of one thing, and it is measured.

**The longest nets in the design span nearly the whole die.**

| net | span |
|---|---|
| `uio_out[6]` | 1,668.2 µm |
| `net4651` | 1,668.2 µm |
| `uio_out[1]` | 1,653.8 µm |
| `uio_oe[1]` | 1,639.4 µm |
| `net6153` | 1,675.4 µm |
| **`net4590`** (the `pc[5]` net) | **712.8 µm** |

The die is **1,724.16 µm** wide. 2,335 nets span more than 400 µm.

**Why they are that long.** The program counter's bits are read from the
instruction memory, and the memory is a bank of flip-flops spread
across the die. `pc[5]` has to travel from wherever its register landed
to wherever the memory's read mux landed — and with four engines each
having a 64-word memory, that mux is in the middle of the design while
the PC registers are wherever the placer put them.

**And the slew limit is what turns a long net into a violation.** The
library's own limit is

```
default_max_transition : 2.5074;
```

and a minimum-size `buf_1` driving a long net blows straight through it.
Measured on the paths in the 4,671 µm run:

| net | load | slew | limit |
|---|---|---|---|
| `_43239_/Y` | 0.448 pF | **5.739 ns** | 2.5074 ns |
| `_43590_/Y` | 0.323 pF | **4.798 ns** | 2.5074 ns |
| `fanout4590/X` | 0.327 pF | 1.691 ns | 2.5074 ns |

So a net can be roughly **350 µm** long before a `buf_1` breaks the slew
limit. The `pc[5]` net at 712 µm is twice that.

### The four routing layers the released design had, and the three this
### one has

This is the part that makes the released design's timing **not
comparable**:

| | routing layers | precheck |
|---|---|---|
| released (`v1.0-tapeout`) | Metal2, Metal3, Metal4, **TopMetal1** | **fails** — 767 TopMetal1 shapes |
| current | Metal2, Metal3, Metal4 | **passes** |

TopMetal1 is **forbidden** on this PDK by the precheck:

```python
# tt-support-tools/precheck/precheck.py:238
forbidden_layers["ihp-sg13cmos5l"] = ["TopMetal1.drawing", "TopMetal1.pin", "TopMetal1.label"]
```

and the check is over the whole GDS, not per-cell:

```python
layout_index = layout.find_layer(layer_info.layer, layer_info.data_type)
if layout_index is not None:
    raise PrecheckFailure(f"Forbidden layer {layer} found in {gds}")
```

So the released design's **+5.042 ns** was achieved with a fourth
routing layer that this design is not allowed to use. It is not a
target to aim at; it is a measurement from a different, submittable-
impossible design.

### What has to change, and it is not a flow setting

The nets have to get shorter, and the levers are all in the design:

1. **The instruction memory is the problem.** A 64-word × 32-bit
   register file per engine is 2,048 flip-flops per engine and it is
   spread over the die. Reading `instr_mem[pc]` is therefore a
   cross-die mux, and the PC bits are the nets that travel.
2. **The IHP SRAM macros are allowed** on this shuttle, and the
   competition's own brief says so: *"For instruction memory, SRAM can
   be more area-efficient than flip-flops, and IHP SRAM macros are
   allowed, including more than one, as long as everything fits and
   passes the Tiny Tapeout precheck."* A macro would put the memory in
   one place and shorten every fetch net.

   **MEASURED, this is available and it fits.** The PDK ships the SRAM
   library (`libs.ref/sg13cmos5l_sram`), and the precheck has no
   SRAM-specific rule -- `SRAM.drawing`, `SRAM.label` and
   `SRAM.boundary` are in `valid_layers_ihp_sg13cmos5l`, and
   `precheck.py` contains no SRAM check at all.

   Each engine needs 64 words × 32 bits = 2,048 bits, and there is a
   one-port macro of exactly that shape and size:

   | macro | size (µm) | note |
   |---|---|---|
   | `RM_IHPSG13_1P_64x64_c2_bm_bist` | **784.48 × 64.36** | 64 words × 64 bits; one engine uses half of it |
   | `RM_IHPSG13_1P_256x32_c2_bm_bist` | 416.64 × 118.78 | four engines fit in one macro, if the ports allow |
   | `RM_IHPSG13_1P_1024x32_c2_bm_bist` | 416.64 × 336.46 | eight engines' worth |

   Four `64x64` macros is 3,138 × 64 µm of area, which fits inside the
   8×4 tiles. The register file's 8,192 flip-flops — the design's
   dominant area cost, per `docs/AREA-BUDGET.md` — become four macros,
   and **every instruction-fetch net becomes a macro output pin
   instead of a cross-die mux.**

   **This is not claimed to be the fix.** It is the measured next
   candidate, and it changes the RTL, so it has to be built and
   measured.
3. **The die does not have to be 1,724 µm wide.** The competition's
   budget is 8×4 tiles, about 1.0 mm², and the die is currently
   1.225 mm². A squarer die has shorter average nets.

Option 2 is the one the competition points at, and it is the one that
attacks the cause rather than the symptom.

### The honest summary of where this stands

| | measured |
|---|---|
| the precheck | **PASSES**, `PRECHECK_RC=0`, every check green |
| the 12 setup violations | root-caused to the resizer's own buffers, and to the long nets underneath them |
| the fix that was tried (cap 4,671 µm) | **measured worse**: 149 violations, 393 slew violations |
| the cap that is in place (200 µm) | 12 violations, **0** slew violations |
| the slow-corner gate | **still open** — 12 violations, need 0 |

**What is NOT claimed:** that the chip is timing-closed. It is not. The
precheck passes and the geometry is clean and the DRC is clean, but the
slow corner misses by 1.32 ns and the fix for that has to come from
shortening the design's nets, not from another number in the config.


## The cap, derived from the span-to-slew relation

Three measurements, and each one moved the number.

| the cap | repair buffers | setup violations | worst setup slack | max-slew violations |
|---|---|---|---|---|
| 200 µm | 11,039 in 4,372 nets | 12 | −1.3196 ns | 0 |
| **350 µm** | **4,234 in 2,725 nets** | 37 | **−0.4535 ns** | **0** |
| 4,671 µm | 39 in 44 nets | 149 | −5.8210 ns | 393 |

4,671 µm is OpenROAD's own threshold and it is worse, because the wire
buffers were doing two jobs. So the cap comes from the **relation
itself**, measured by joining the global router's guide (the net spans)
with the signoff STA (the slew at each driving cell) over **24,844 path
rows**:

| net span | rows | median slew | max slew |
|---|---|---|---|
| 0–100 µm | 9,059 | 0.163 ns | 1.324 ns |
| 100–200 µm | 4,569 | 0.312 ns | 1.653 ns |
| 200–300 µm | 2,683 | 0.477 ns | 1.920 ns |
| **300–400 µm** | 1,971 | 0.542 ns | **2.258 ns** |
| 400–600 µm | 2,286 | 0.950 ns | **3.954 ns** ← over |
| 600–900 µm | 2,006 | 1.503 ns | **3.337 ns** ← over |

The library's limit is `default_max_transition : 2.5074`. **The slew
stays inside it up to about 400 µm and goes over it beyond that.** So
350 µm is the cap that keeps every split piece legal: it selects the
7.1 % of nets that are genuinely long — 2,876 of 40,581 — with a quarter
of the buffers that 200 µm needs.

And that is what matters for the timing: at 200 µm the repair inserted
**11,039 buffers in 4,372 nets**, and **26 of them sat on the one path
that matters** (8.937 ns of a 19.784 ns arrival). At 350 µm there are
fewer nets to split, so fewer buffers on that path, and each split is
still short enough to keep the slew legal.

**What is not claimed: that 350 µm closes the slow corner.** The
acceptance test is still `timing__setup_vio__count__corner:nom_slow_1p08V_125C == 0`,
and that number has not been measured for this cap yet.


## The 350 µm repair, measured

The repair at 350 µm ran, and the buffer count is the prediction from the
span-to-slew relation confirmed:

```
+ repair_design -verbose -max_wire_length 350.0 -slew_margin 10.0 -cap_margin 10.0
[INFO RSZ-0034] Found 24 slew violations.
[INFO RSZ-0035] Found 19 fanout violations.
[INFO RSZ-0036] Found 5 capacitance violations.
[INFO RSZ-0038] Inserted 4234 buffers in 2725 nets.
```

**4,234 buffers in 2,725 nets**, against **11,039 in 4,372** at 200 µm.
The netlist counts confirm it:

| buffer | 200 µm | 350 µm |
|---|---|---|
| `wire*` | 8,612 | **3,379** |
| `max_length*` | 2,389 | **817** |
| `fanout*` | 7,726 | 7,726 |

**And the congestion did not move:**

| layer | 200 µm | 350 µm |
|---|---|---|
| Metal2 | 88.72 % | 88.19 % |
| Metal3 | 92.34 % | 92.44 % |
| Metal4 | 57.56 % | 58.47 % |

So 350 µm is **6,805 fewer buffers — 2.6× fewer — for the same
congestion**. Whether it closes the slow corner is the number at step 57
(the signoff STA), and that has not been measured yet.


## The 350 µm signoff result: the worst slack improves 2.9x, to −0.45 ns

The run with 350 µm reached the signoff STA. Its summary, at the slow
corner:

| | 200 µm | **350 µm** |
|---|---|---|
| setup violations | 12 | 37 |
| **worst setup slack** | −1.3196 ns | **−0.4535 ns** |
| setup TNS | −13.55 ns | **−7.85 ns** |
| max-slew violations | 0 | **0** |
| max-cap violations | 0 | **0** |
| hold violations | 0 | **0** |

**So the worst path improved 2.9× and the total TNS 1.7×, with the slew
and cap checks still clean.** The violation *count* went up (12 → 37)
because the previously-safe endpoints also came closer to the edge —
TNS is the honest figure and it halved.

### And the path is a third of the size it was

| | 200 µm | **350 µm** |
|---|---|---|
| cells on the worst path | 46 | **24** |
| wire-length repair buffers | 26 | **6** |
| fanout repair buffers | 4 | 6 |
| clock tree | 5 | 5 |
| **the design's own logic** | 11 (3.230 ns) | **7 (3.631 ns)** |

The 26-deep wire-buffer chain is now 6 cells. What is left is 6 wire
buffers, 6 fanout buffers, the clock tree and 7 logic cells — and the
logic is still 3.63 ns against a 17 ns budget.

### And it is the SAME net, in two engines

The 37 violators come from **two** startpoints, and they are the same
bit in two engines:

| startpoint | violators | what it is |
|---|---|---|
| `_54069_/Q` | 25 | `u_pio.g_engine[3].pc[5]` |
| `_47559_/Q` | 12 | `u_pio.g_engine[0].pc[5]` |

So the remaining 0.45 ns is the program counter's bit 5, in whichever
engine lands worst. That is the root cause named earlier in this
document — the instruction memory is a bank of flip-flops spread across
the die, so `instr_mem[pc]` is a cross-die mux — and the cap is now as
far as a flow setting can take it.

**What is still not claimed: that this closes the gate.** It needs
0 violations and the worst path is −0.4535 ns. What is now measured is
that the *cap* has taken the shallow-violation regime to its limit, and
what remains is the long-net design issue.


## The slack margin is NOT the lever: measured, and it is a no-op

The post-GRT resizer at step 44 repairs against parasitics it *estimates*
from the global route, and it reported "No setup violations found" while
signoff found 37 violations and a worst path of −0.4535 ns. So the obvious
next move was its setup margin — `GRT_RESIZER_SETUP_SLACK_MARGIN`, which
defaults to 0.025 ns and reaches OpenROAD as
`repair_timing -setup_margin`.

**It was set to 0.5 ns — the measured gap plus a little — and MEASURED,
and it is a no-op:**

```
+ repair_timing -verbose -setup -setup_margin 0.5 -max_buffer_percent 50.0
[INFO RSZ-0098] No setup violations found
```

With the margin at 0.5 ns the resizer still sees the design as clean.
So the resizer's *estimate* is not 0.45 ns rosier than the extracted
signoff — it is more than 0.5 ns rosier, and the margin would have to be
pushed much further to bite.

**So the margin is reverted to its default**, and the measurement is
recorded here rather than the change left in. What it establishes is
that the gap is in the *parasitics*, not in the margin: the resizer's
`estimate_parasitics -global_routing` cannot see what the extracted SPEF
sees, and no margin small enough to be safe fixes that.

## A SECOND failing gate: 8,674 hold violations, and the corner override is why

Everything above is about `timing__setup_vio__count`. The CI's own deferred
errors name **two** gates:

```
One or more deferred errors were encountered:
Setup violations found in the following corners:
* nom_slow_1p08V_125C
Hold violations found in the following corners:
* nom_fast_1p32V_m40C
* nom_typ_1p20V_25C
```

The hold gate is not in any earlier note, and it is much bigger:

| metric | value |
|---|---|
| `timing__hold_vio__count` | **8,674** |
| `timing__hold__wns__corner:nom_fast_1p32V_m40C` | **−0.1766 ns** |
| `timing__hold_vio__count__corner:nom_fast_1p32V_m40C` | 8,667 |
| `timing__hold_vio__count__corner:nom_typ_1p20V_25C` | 7 |
| `timing__hold_vio__count__corner:nom_slow_1p08V_125C` | **0** |

### The mechanism: the resizer can only see one corner

`RSZ_CORNERS` and `PNR_CORNERS` were set to `["nom_slow_1p08V_125C"]`, which
made the resizer run

```
+ define_corners nom_slow_1p08V_125C
```

**one corner** — the corner where hold is CLEAN (+0.059 ns slack). The fast
corner, where 8,667 of the 8,674 hold violations are, is never loaded, so
the resizer reports

```
[INFO RSZ-0033] No hold violations found.
```

and repairs nothing.

### The proof, from the CI run that had NO override

CI run 48857041916 had no corner keys, so the resizer fell back to
`STA_CORNERS` — all three:

```
+ define_corners nom_fast_1p32V_m40C nom_slow_1p08V_125C nom_typ_1p20V_25C
[INFO RSZ-0046] Found 8839 endpoints with hold violations.
```

It saw 8,839 hold endpoints and repaired them down to 83. With the
single-corner override it cannot see them at all.

### The fix

The corner override is **removed** — both keys, back to `STA_CORNERS` = all
three, which is what the released passing design used (it had no corner
keys at all). The 350 µm wire-length cap stays.

**The acceptance tests are BOTH numbers:**

```
timing__setup_vio__count__corner:nom_slow_1p08V_125C == 0
timing__hold_vio__count                            == 0
```

**Not claimed:** that removing the override closes either gate. With all
three corners and no cap change, CI run 48857041916 had 17 setup and 0
hold. The combination *all three corners + the 350 µm cap* has never been
run; that run is the measurement.

**Run 2026-12-28 01:49 UTC (all three corners + 10000 um wire cap): setup 151 (WNS -5.4311 ns), hold 0** — the hold gate is closed with the corner override removed; the setup gate is still open and the 10000 um cap is worse than the 350 um cap (37).
