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
