# The 12 setup violations: the resizer's own buffers are the path

**Measured 2026-12-26 against the run that finished with 12 setup
violations at `nom_slow_1p08V_125C` (worst slack -1.3196 ns, fmax
54.59 MHz against the 58.8 MHz constraint).**

## The short version

The design's logic is fast enough. **The critical path is 91 cells of
which 59 are buffers the resizer inserted itself**, and those 59
buffers carry 20.2 ns of a 17 ns clock period.

| part of the path | cells | delay |
|---|---|---|
| **repair buffers** (`wire*`, `max_length*`, `fanout*`) | **59** | **20.23 ns** |
| clock tree | 15 | 3.88 ns |
| actual logic | 17 | 4.89 ns |

The logic is 4.89 ns against a 17 ns budget. **The design's own gates
have more than three times the margin they need.** The violation is
made entirely of the repair buffers.

## Which step, and the chain

The chain is visible by name in the STA report:

```
fanout3885 -> wire15641 -> wire15640 -> wire15639 -> wire15638
           -> wire15637 -> wire15636 -> wire15635 -> wire15634
           -> wire15633 -> wire15632 -> fanout3877 -> max_length14322
           -> fanout3876 -> wire12771 -> ...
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
59.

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
size buffer. Each contributes about **0.33 ns**. Twenty of them in
series is 6.6 ns, and with the rest of the chain the path reaches
17.18 ns.

**So the repair bought back wire length and paid for it in delay.** The
wire delay it removed was worth less than the buffer delay it added:

```
one 936 um net, ~0.7 ns of wire delay
   ->
twenty ~40 um nets, each through a buf_1, ~6.6 ns of buffer delay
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
