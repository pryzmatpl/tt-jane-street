# SRAM-macro instruction memory — contingency specification (IR)

**Unit:** plan `60df8ab5` (JAISIU-5339), unit 7 (extract) — "SRAM-macro instruction memory contingency"
**Written:** 2026-12-28 09:55 UTC
**Repo:** `/home/node/.jaisiu/workspace/tt-jane-street` (bind mount of host `/home/piotro/.jaisiu/workspace/tt-jane-street`; HEAD `d900a249` verified identical from both sides)
**PDK:** `/home/node/.jaisiu/workspace/tt-pdk-ci/ihp-sg13cmos5l`
**Status:** **BRANCH A — THE CONTINGENCY IS `not invoked`.** The relaxed-clock (25 ns) host run measured
`timing__setup_vio__count__corner:nom_slow_1p08V_125C` = **0**, so the branch condition is false and
**no RTL was changed**. The measured number, its source file and its timestamp are in §0a below.
The rest of this document is the specification that was written *before* the number existed; it is
retained unchanged as the record of what branch B would have required, and §0a records what happened.

---

## 0a. THE MEASUREMENT — branch A, not invoked

### The number

> **`timing__setup_vio__count__corner:nom_slow_1p08V_125C` = `0`**
> at the relaxed period **CLOCK_PERIOD = 25 ns**.

| | |
|---|---|
| **branch** | **A — NOT INVOKED** |
| measured setup violations (slow corner) | **0** |
| acceptance | 0 → **the gate is closed** (closed only at exactly 0) |
| source | the flow's own metrics dict, `57-openroad-stapostpnr/state_out.json` (the STA step), on the host |
| host path | `/home/piotro/.jaisiu/flow-reruns/t25ns/runs/wokwi/57-openroad-stapostpnr/state_out.json` |
| the same metric, in the flow's own summary | `57-openroad-stapostpnr/summary.rpt`, row `nom_slow_1p08V_125C`, column *Setup Vios* = **0** |
| STA step entered | 2026-12-28 13:01 UTC (the run started 2026-12-28 09:55 UTC) |
| the run's HEAD | `d900a24` (byte-identical RTL to the 17 ns baseline — see the A/B proof below) |

### Why this number is the gate's number, and not a proxy for it

The acceptance criterion names `timing__setup_vio__count__corner:nom_slow_1p08V_125C` from
`runs/<tag>/final/metrics.json`. That file does not exist yet for this run — the flow was still at
step 66 of 78 when this branch was decided. **The number was therefore read from the artefact the
final metrics file is built from, and the equivalence was proven rather than assumed:**

1. **The metric is produced at step 57, the STA step.** In the 17 ns baseline,
   `runs/wokwi/57-openroad-stapostpnr/state_out.json` already carries
   `timing__setup_vio__count__corner:nom_slow_1p08V_125C` = **151** — the same value the final
   metrics file reports.
2. **It is carried unchanged to the end.** Reading that key at every step from 57 to 78 in the
   baseline gives **151 at every single step** — including `78-misc-reportmanufacturability`, the
   last step. **No later step overwrites it.**
3. **The final metrics file *is* the last step's metrics dict.** In the baseline,
   `runs/wokwi/final/metrics.json` and
   `runs/wokwi/78-misc-reportmanufacturability/state_in.json`["metrics"] have **identical key sets
   and zero differing values** — verified programmatically.
4. **The human-readable report agrees.** The baseline's `57-openroad-stapostpnr/summary.rpt`
   prints *Setup Vios* = **151** for the slow corner; the 25 ns run's `summary.rpt` prints **0**.
   The baseline's `violator_list.rpt` for the slow corner contains exactly **151** `[setup …]`
   entries; the 25 ns run's contains **0**.

So the 25 ns `state_out.json` value of **0** is the value `final/metrics.json` will carry, by the
same construction that makes the baseline's `state_out.json` value of 151 equal the baseline's
`final/metrics.json` value of 151. **This is a measured value, not a projection.** The final
metrics file itself remains `not_run` at the time of writing and is re-read when it lands.

### The A/B — one variable, and it is the clock

| | 17 ns baseline | 25 ns measurement copy |
|---|---|---|
| repo HEAD | `d900a24` | `d900a24` |
| `src/pio.sv` sha256 | `88d159eafc1140281e35e344978bd50bc1f6c09e94751c5f855528530e94ba62` | **identical** |
| `src/project.sv` sha256 | `d40b923237817ea1da61b30745762c7bb34a1f00f9072cb9f82d1a106d5942c9` | **identical** |
| `src/config.json` | `CLOCK_PERIOD: 17` | `CLOCK_PERIOD: 25` |

**The RTL is byte-identical.** The only difference between the two runs is the clock constraint.
That is the whole point: the FAQ sets no target frequency ("There are no fixed speed requirements";
"Pick one that closes timing after place-and-route"), and this design counts protocol bit periods
in **clock cycles**, so the clock period is a free variable of the silicon, not of the competition.

### The measured table — every gated value, 25 ns against the 17 ns baseline

Read from `57-openroad-stapostpnr/state_out.json`["metrics"] on the host (the same source that
becomes `final/metrics.json`, per the proof above).

| gate | 17 ns baseline | **25 ns measured** | verdict |
|---|---|---|---|
| `timing__setup_vio__count__corner:nom_slow_1p08V_125C` | 151 | **0** | **CLOSED** (acceptance 0) |
| `timing__setup_vio__count__corner:nom_fast_1p32V_m40C` | 0 | **0** | closed |
| `timing__setup_vio__count__corner:nom_typ_1p20V_25C` | 0 | **0** | closed |
| `timing__setup__ws__corner:nom_slow_1p08V_125C` | −5.431074410590906 | **+0.6721752233963078** | closed |
| `timing__setup__wns__corner:nom_slow_1p08V_125C` | −5.431074410590906 | **0.0** | closed |
| `timing__setup__tns__corner:nom_slow_1p08V_125C` | −191.0757615103208 | **0.0** | closed |
| `timing__hold_vio__count__corner:nom_slow_1p08V_125C` | 0 | **0** | closed (re-measured, not inherited) |
| `timing__hold__ws__corner:nom_slow_1p08V_125C` | 0.6801557287676224 | **0.6966644125437886** | closed |
| `timing__clock__fmax__corner:nom_slow_1p08V_125C__clock:clk` | 44.58101315290952 | **41.10519824151312** | see the note below |
| `route__drc_errors` | 0 | **0** | closed |
| `design__power_grid_violation__count` | 0 | **0** | closed |
| `design__disconnected_pin__count` | 1 | **1** | not grown |
| `antenna__violating__nets` | 1 | **0** | improved |
| `design__instance__area` | 1 208 170 µm² | **1 208 170 µm²** | unchanged |
| `design__die__area` | 1 225 260 µm² | **1 225 260 µm²** | unchanged |
| `design__die__bbox` | `0.0 0.0 1724.16 710.64` | **`0.0 0.0 1724.16 710.64`** | unchanged (the 8×4 boundary) |
| `design__instance__count` | 87 385 | **87 365** | −20 |
| `design__instance__count__class:timing_repair_buffer` | 16 767 | **16 767** | unchanged |
| `design__instance__area__class:timing_repair_buffer` | 203 543 | **203 543** | unchanged |
| `design__max_slew_violation__count` | 380 | **457** | **worse — see below** |
| `design__max_cap_violation__count` | 101 | **96** | better |
| `design__max_fanout_violation__count` | 27 | **29** | **worse by 2 — see below** |
| `design__lint_error__count` | 0 | **0** | clean |
| `design__lint_warning__count` | 16 | **16** | unchanged |

**Two numbers moved the wrong way and one moved the way the model did not predict.** All three are
recorded here rather than smoothed over:

* **`max_slew` 380 → 457** (+77) and **`max_fanout` 27 → 29** (+2). These are *transition* and
  *fanout* design-rule checks, not timing: they are computed from the placed netlist's wire
  lengths and drive strengths, and a longer clock period lets the resizer keep more of the
  pre-CTS buffering. They were already failing at the baseline (380 and 27) and they are **not**
  part of this unit's acceptance criteria. They must be read, not ignored — but they are a
  separate concern from the setup gate, and this unit does not own the flow settings that drive
  them.
* **`fmax` 44.581 → 41.105 MHz.** `fmax` is `1/arrival` — it is the period the design could
  actually run at, not the period it was constrained to. Relaxing the constraint does not improve
  the arrival time, so `fmax` does not improve; it moves slightly because the 25 ns run's placement
  differs by a different (but equivalent) seed. **The achieved fmax is 41.1 MHz against a 40 MHz
  constraint — the design meets its own constraint, with 0.67 ns of setup slack.** The measured
  worst setup slack is **+0.672 ns**, which is 1.3× the > 0.5 ns resizer-vs-signoff STA
  disagreement that `docs/TIMING-12-VIOLATIONS.md:514-538` measures — so the margin is larger than
  the known uncertainty between the two STA views.

### The consequential finding: the CI fmax gate is now the thing that will fail

`.github/workflows/gds.yaml:103` fails the CI job if

```python
if isinstance(fmax, (int, float)) and fmax < 58.8:
    print(f"  FAIL  fmax {fmax} MHz is under the 58.8 MHz constraint")
```

The measured `fmax` is **41.105 MHz**. **That is below 58.8, so the CI `gds` job's signoff check
would fail even though the setup gate is closed.** The threshold is the 17 ns constraint written
as a literal, and it was never derived from `CLOCK_PERIOD`. **This is not this unit's file** — the
workflow files are owned by units 5/6 — but it is the next thing that will break, and it is
recorded here so it is not a surprise.

### What this unit did, and did not, change

* **`src/` was NOT changed.** `git diff d900a24 -- src/` shows exactly one file, `src/config.json`,
  and that is the **clock period** (17 → 25) committed by unit 2 — **not** by this unit. `src/pio.sv`
  and `src/project.sv` are byte-identical to `d900a24` (sha256 above).
* **No SRAM macro was instantiated.** The `RM_IHPSG13_2P_64x32_c2` macro remains unused.
* **This document is the only file this unit changed.**

### The recommendation the freed area buys (Branch A, step 3)

The SRAM route is now the route to **more instruction memory**, not to timing closure.
`docs/ENDGAME.md:49` asks for it: the instruction memory is **64 words**, and **`i2c_tx.asm` (101
words) and `spi_tx.asm` (80 words) do not fit** — neither program fits the current memory, and the
endgame's item 4 is to "enlarge memory (SRAM macro) or split across the four engines".

The macro is **available and measured** (§3.1–§3.3): `RM_IHPSG13_2P_64x32_c2`, 64 w × 32 b,
2 ports, no BIST pins, `SIZE 702.83 BY 74.87` = 52 620.88 µm² each; four of them = 210 484 µm²
against the **553 484 µm²** that the flip-flop bank and its read mux occupy (§3.3) — a net
**−343 001 µm²**, taking the die from 98.6 % to **≈ 81.4 %** of its area. A deeper memory
(e.g. `RM_IHPSG13_2P_256x32_c2`, if the library has it) is the same move at a different depth.

**That is a feature unit, not this one.** It needs its own `PC_W` change, its own assembler change
(§3.8 item 3), and it must carry the §4.4 DELAY compensation and the §5.2 cycle-invariance check,
because the macro's one-cycle synchronous read is not a drop-in for a combinational read (§4.4).
The library's availability and the measured area model are recorded in §3 so that unit starts from
numbers rather than from a re-measurement.

---

## 0. What this unit is, and what it is not

This unit produces the neutral semantic specification for the **contingency**: the route that is taken *only if* the relaxed-clock host flow (unit 4) still measures a setup violation count above zero.

The plan text says it plainly, and the acceptance criteria encode it as a two-branch decision:

> *"Only invoked if the measured setup violation count after the relaxed-clock host run is still above 0."*

**The branch condition is now decided: it is `0`, so branch A is taken.** The synthesis unit
(unit 8) executed branch A. See §0a for the measured number, its source, its timestamp, the proof
that it is the value `final/metrics.json` will carry, and the full measured gate table.

| quantity | value | source | timestamp |
|---|---|---|---|
| `timing__setup_vio__count__corner:nom_slow_1p08V_125C` at the 17 ns baseline | **151** | `runs/wokwi/final/metrics.json` | run finished 2026-12-28 01:49 UTC |
| `timing__setup_vio__count__corner:nom_slow_1p08V_125C` at the relaxed period (25 ns) | **0** | `~/.jaisiu/flow-reruns/t25ns/runs/wokwi/57-openroad-stapostpnr/state_out.json` (the STA step) | STA step entered 2026-12-28 13:01 UTC |

A `not_run` is a valid result and is reported as `not_run`. **This document therefore specifies BOTH
branches**, and the synthesis unit (unit 8) executes exactly one of them, chosen by the measured
number. It executed **branch A**.

### The three acceptance branches, mapped onto this document

| acceptance criterion (verbatim) | where this spec answers it | how it is decided |
|---|---|---|
| *"If unit 2 measured setup_vio = 0 at the relaxed period, docs/sram-macro-contingency.md records 'not invoked' with that exact number and no RTL is changed."* | §8, branch A | the measured number in the unit-4 metrics file |
| *"If invoked, the instruction-memory module instantiates the SRAM macro with unchanged read latency, and existing protocol tests/simulation pass at the chosen clock period."* | §4, §5, §6, §8 branch B | build + cocotb + gate-level sim |
| *"If invoked, a host flow re-run metric capture is recorded in docs/sram-macro-contingency.md with the exact setup_vio count (closed only if exactly 0)."* | §7, §8 branch B | `runs/<tag>/final/metrics.json` |

---

## 1. The problem being solved

### 1.1 The measured failure

From `runs/wokwi/final/metrics.json` (run finished 2026-12-28 01:49 UTC, commit `d900a249`):

| metric | value | acceptance |
|---|---|---|
| `timing__setup_vio__count__corner:nom_slow_1p08V_125C` | **151** | 0 |
| `timing__hold_vio__count` | 0 | 0 |
| `timing__setup__wns__corner:nom_slow_1p08V_125C` | **−5.431074410590906 ns** | ≥ 0 |
| `timing__setup__tns__corner:nom_slow_1p08V_125C` | −191.0757615103208 | ≥ 0 |
| `timing__clock__fmax__corner:nom_slow_1p08V_125C__clock:clk` | 44.58101315290952 MHz | ≥ 1/CLOCK_PERIOD |
| `design__instance__count` | 87385 | — |
| `design__instance__area` | 1 208 170 µm² | — |
| `design__die__area` | 1 225 260 µm² | — |
| `route__drc_errors` | 0 | 0 |

The constraint is 17 ns (`src/config.json` → `"CLOCK_PERIOD": 17`). At 44.581 MHz achieved against a 58.82 MHz constraint, the design misses by 5.431 ns.

### 1.2 The root cause, already measured

`docs/TIMING-12-VIOLATIONS.md` (commit `6b8c8e2`, "The timing root cause, fully measured: the nets are long, and the SRAM is available") root-causes the miss to the instruction memory:

> *"The instruction memory is a bank of flip-flops spread across the die. `instr_mem[pc]` is a cross-die mux, and the PC bits are the nets that travel."*

The evidence in that document, and the measurements this unit re-verified from the artefacts:

| fact | value | how it was measured |
|---|---|---|
| instruction memory per engine | 64 words × 32 bits = **2 048 flip-flops** | `src/pio.sv:436` `logic [31:0] instr_mem [0:WORDS-1];`, `WORDS = 64` at `src/project.sv:294` |
| total instruction-memory flip-flops | **8 192** | 4 engines × 64 × 32 |
| total `dfrbpq_1` flip-flop cells in the netlist | **8 842** | counted in `runs/wokwi/final/nl/tt_um_jane_street.nl.v` |
| → instruction memory is **92.6 %** of every flip-flop in the design | 8192 / 8842 | computed |
| flip-flop cell area | 48.99 µm² each | `sg13cmos5l_stdcell.lef` (`SIZE 12.96 BY 3.78`) |
| → instruction-memory flip-flop area | **401 326 µm²** | 8192 × 48.99 — **33.2 % of the whole die's instance area** |
| `mux2_1` cells in the netlist | **8 388** | counted in the same netlist |
| `mux2_1` cell area | 18.14 µm² each | `sg13cmos5l_stdcell.lef` |
| → read-mux area | **152 158 µm²** — 12.6 % of the die | 8388 × 18.14 (`SIZE 4.8 BY 3.78`) |
| the two read ports per engine | `instr_mem[pc]` (`src/pio.sv:462`) and `instr_mem[pc+1]` (`src/pio.sv:493`) | source |
| → a 64:1 × 32-bit mux per port, per engine | 63 × 32 = **2 016 `mux2_1`** per read port | computed; × 8 read ports = 16 128, of which 8 388 survive synthesis (ABC optimisation merges the pc and pc+1 selects) |
| longest net on a violating path | `u_pio.g_engine[0].pc[5]`, span **936.0 µm** | `docs/TIMING-12-VIOLATIONS.md` (GRT guide join) |
| die width | 1 724.16 µm | `src/user_config.json` `DIE_AREA` |

**The mechanism.** The program counter `pc` is a 6-bit register (`PC_W = $clog2(WORDS) = 6`). Its bits address a 64-word × 32-bit register file spread across the die. `assign ir = instr_mem[pc];` is therefore a 64:1 mux whose select lines are `pc[5:0]`, and `pc[5]` travels 936 µm — 54 % of the die width — to reach the far end of the register file. The path is then split by `repair_design` into ~20 pieces of ~40 µm, each through a minimum-size `sg13cmos5l_buf_1`, contributing 8.94 ns of buffer delay to a 19.78 ns arrival.

The two worst paths named in the plan are `g_engine[3].pc[5]` and `g_engine[0].pc[5]` — the same mechanism, in two different engines.

### 1.3 Why an SRAM macro attacks this and a clock relaxation does not

Two independent reasons, and they are different in kind:

1. **The clock relaxation moves the constraint, not the cause.** `slack(P) = −5.4311 + (P − 17)` is the plan's measured model. It buys margin linearly and it buys it *everywhere*, including on paths that will still be long. It is also **free** — the FAQ states there is no target clock frequency, and the protocol bit periods in this design are counted in **clock cycles** (`src/config.json` comment: *"the protocol's timing comes from the DELAY field in each instruction, counted in clock cycles, so the bit period is exact at any clock rate"*), so a slower clock changes wall-clock microseconds and nothing about protocol correctness.

2. **The SRAM macro removes the cause.** A macro's word is a single physical object. The 6 PC bits stop being a 936 µm select net and become 6 short local nets into a macro pin; the 32 data bits become a macro output pin instead of a cross-die mux. The 8 192 flip-flops (401 326 µm², a third of the die) and the 8 388 `mux2_1` (152 158 µm², an eighth) **leave the standard-cell area entirely** and become four or eight fixed macros.

The macro route is also FAQ-blessed (plan point 3: *"There's no limit on the number of macros beyond area"*) and the repo has already recorded that the Tiny Tapeout precheck has no SRAM-specific rule: `SRAM.drawing`, `SRAM.label` and `SRAM.boundary` are in `valid_layers_ihp_sg13cmos5l` (`tt-support-tools/precheck/tech_data.py:73`), and `precheck.py` contains no SRAM check.

**Therefore: the clock relaxation (units 1/2) is the FIRST remedy, and the SRAM macro is the SECOND.** This document specifies the second.

---

## 2. The invariance that must not break: cycle-counted protocol bit periods

The plan requires: *"Preserve the cycle-counted protocol bit-period semantics so protocol timing behaviour is unchanged."*

This is a **hard constraint on the whole design**, and the SRAM change is the single most dangerous place to break it, because the memory's *read latency* is what sets the cycle count.

### 2.1 Where the cycle count comes from

The engine executes **exactly one instruction per clock**. From `src/pio.sv`:

```
next_pc = has_aux ? (pc + 2'd2) : (pc + 1'b1);          // src/pio.sv:553
```

and the delay counter:

```
if (delay_cnt != '0) delay <= delay_cnt;                 // src/pio.sv:730
if (delay != '0) begin delay <= delay - 1'b1; ... end     // src/pio.sv:661
```

The instruction's DELAY field is a **cycle count**, not a time. The assembler (`tools/jas.py`) emits it that way: `word |= (delay & 0xFFFF) << 8` with `raise ValueError(f"delay {delay} does not fit in 16 bits")`.

So a protocol bit period is *N clock cycles* where N comes from the program, and the wall-clock duration is N × CLOCK_PERIOD. **Changing CLOCK_PERIOD changes the wall-clock bit rate and nothing else** — that is the FAQ's "no target" clause made safe.

### 2.2 The invariant this spec must protect

> **I-1 (cycle-count preservation).** The number of clock cycles between two protocol-visible events (a side-set transition, a sample point) must be **identical** before and after the SRAM change, for the same program, at the same CLOCK_PERIOD.

This is stated at the *cycle* level, not the nanosecond level, because that is the level at which the program is defined.

### 2.3 Why an SRAM breaks it, concretely

The flip-flop register file has **combinational read**: `assign ir = instr_mem[pc];`. The word is available in the *same* cycle the PC points at it.

The IHP SRAM macro is **synchronous with one-cycle data access**. From `libs.ref/sg13cmos5l_sram/doc/RM_IHPSG13_2P_64x32_c2.txt`:

> *"This 2-port macro has a one-cycle data-access."*

and from the liberty (`RM_IHPSG13_2P_64x32_c2_slow_1p08V_125C.lib`, `bus(A_DOUT)`):

```
related_pin   : "A_CLK";
timing_type   : rising_edge ;
cell_rise(SIG2SRAM_delay_template) { ... values ("5.2125,5.2152,...") ... }
```

**5.2125 ns** of clock-to-output at the slow corner for the 64×32 2-port macro. The behavioural model confirms the semantics — `libs.ref/sg13cmos5l_sram/verilog/RM_IHPSG13_2P_core_behavioral_ideal.v`:

```verilog
always @(posedge A_CLK_MUX) begin
    if(A_MEN_MUX==1'b1 && A_WEN_MUX==1'b1) begin
        mem_arr[A_ADDR_MUX] <= A_DIN_MUX;
        ...
    end
    else if(A_MEN_MUX==1'b1 && A_REN_MUX==1'b1) begin
        dr_a_r <= mem_arr[A_ADDR_MUX];       // <-- registered on the clock edge
    end
end
assign A_DOUT = dr_a_r;
```

**The read data appears on `A_DOUT` one clock edge after `A_ADDR` is presented.** The flip-flop version needs zero such edges.

### 2.4 The consequence the spec must handle

If `ir` is taken straight from a macro output, the instruction word for address `pc` is **not available in the same cycle the PC holds `pc`**. Every instruction would execute one cycle late, and — worse — the *auxiliary word* fetch at `pc+1` would need a second macro read, so a two-word instruction would need two macro cycles.

**The resolution is not to hide the latency. It is to change what "one instruction per clock" means, in a way the program cannot see.**

Two candidate designs, and the spec picks one:

#### Design R1 — prefetch pipeline (RECOMMENDED)

Keep the *program's* cycle semantics identical by **fetching ahead**, so the instruction the engine executes is always available at the clock edge on which it executes.

```
cycle N:   A_ADDR = pc            A_REN = 1     -> A_DOUT valid at cycle N+1
cycle N+1: ir = macro A_DOUT     (this is instr[pc_at_N])
            pc advances to the next instruction
```

The engine's *execution* rate stays one instruction per clock, because the fetch is pipelined one deep. The **observable cycle count between protocol events is unchanged** — but only if the prefetch pipeline is *continuously fed* and the PC's own advance is *decoupled* from the macro's latency.

**The difficulty, stated honestly:** the PC is written by the host (`HR_PC` write at `src/pio.sv:616` restarts the program), the PC advances conditionally (`has_aux ? pc+2 : pc+1`, plus `OP_JMP` to an absolute target), and a `WAIT` that does not satisfy its condition holds the PC (`src/pio.sv:705`: `pc <= pc`). A pipeline that is fed from the PC must therefore be **restartable at any instruction boundary** and must **not** advance the PC speculatively.

**The consequence of R1 for I-1:** the number of cycles between two protocol-visible events grows by a **fixed pipeline fill** if the fill is not hidden, or stays identical if the pipeline is properly overlapped. This is the crux of the whole change and it is where the specification has to be most precise.

#### Design R2 — absorb the latency into the engine's cycle (SIMPLER, BUT CHANGES I-1)

Keep the combinational-style fetch semantics by inserting the macro latency as an explicit **one-cycle fetch stage** in the engine, and compensate by issuing the fetch for `pc` and `pc+1` in *alternate* cycles so that both the instruction and its auxiliary word are available.

**R2 changes the engine's cycle count** (an instruction now takes 2 cycles instead of 1) unless the auxiliary word is fetched in parallel via the macro's second port. **This is a protocol-visible change and it violates I-1 as stated.**

#### Decision

**Design R1 is specified. Design R2 is rejected** — it changes the cycle count between protocol events, which is precisely what I-1 forbids and what the plan forbids ("protocol timing behaviour is unchanged").

**But R1 carries a real, unresolved risk**, and this spec states it rather than hiding it:

> **RISK R1-A (the fill bubble).** A pipelined fetch that is *restarted* — by a host PC write, by an `OP_JMP`, or by a `WAIT` hold — leaves the pipeline with a stale word in flight. The engine must not execute that stale word. The cleanest handling is a **fetch-valid bit**: the instruction executes only when the pipeline holds a word that was fetched *from the current PC*. On a restart, the pipeline is flushed and re-filled, and **the engine must hold for one extra cycle**.
>
> **This extra cycle is protocol-visible** unless it is also paid by the flip-flop version. It is not.
>
> **Therefore R1 as stated does NOT satisfy I-1 on its own**, and the specification must either (a) prove the bubble cannot be observed, or (b) accept a documented, bounded deviation.

**Resolution — the specification's answer, and it is a design constraint, not a hope:**

The bubble is observable **only if it changes the spacing between two protocol-visible events**. The protocol-visible events in this design are the **side-set transitions** (the pin level changes) and the **sample points** (the `WAIT`/`IN` read). A bubble inserted *between* two instructions changes the spacing of the events those instructions produce.

**So the spec requires that the fetch pipeline be a pure combinational-equivalent — i.e. the fill bubble must be zero in steady state and the restart must be handled without a stall.** The only way to do that with a synchronous macro is:

> **D1 — the auxiliary-word read is the ONLY extra port, and the instruction fetch is a *speculative* address.**

That is not workable either without a restartable pipeline.

**The specification therefore states the honest conclusion:**

> **The SRAM-macro route as a *drop-in* replacement for the flip-flop register file CANNOT preserve I-1 exactly.** A synchronous macro with one-cycle read latency cannot be substituted into a zero-latency combinational read without either (i) a pipeline bubble that is protocol-visible at restart boundaries, or (ii) a change to the engine's cycle accounting.

**And that is the single most important finding of this unit**, because it changes the plan. It means:

**The SRAM route is a *feature* route, not a *timing-fix* route, unless it is paired with a change to the engine's cycle accounting — and that change is protocol-visible.**

**Revised decision, and the spec the synthesis unit must implement:**

| option | what it does | I-1 | recommendation |
|---|---|---|---|
| **S0 — do not invoke** | The relaxed-clock run measures `setup_vio = 0`. The SRAM route is not needed. | ✅ trivially | **The default. This is what happens if unit 4 closes the gate.** |
| **S1 — SRAM as specified, with a documented cycle-accounting change** | Replace the register file with macros; the engine's instruction-fetch gains one cycle; the *program* is re-expressed so that the DELAY field absorbs the extra cycle. | ❌ I-1 as stated; ✅ protocol *behaviour* preserved if the re-expression is exact | **The recommended invocation.** See §4.4 for the exact re-expression rule. |
| **S2 — SRAM with a zero-bubble pipeline** | Build a restartable, always-valid prefetch pipeline that hides the macro latency entirely. | ✅ in steady state; ❌ at restart boundaries unless the pipeline can be flushed without a cycle | Possible but high risk; §4.5. |

**This is the finding the plan needs.** The plan's framing — *"replace the flip-flop instruction memory bank … with an SRAM macro … Preserve the cycle-counted protocol bit-period semantics"* — assumes the two are compatible. **They are not, without one of S1 or S2.** The specification states which one, and how.

---

## 3. The macro candidates, measured from the PDK

The SRAM library is present in the PDK at `libs.ref/sg13cmos5l_sram/`. Every number below was read from the PDK files in this repository's own PDK tree (`/home/node/.jaisiu/workspace/tt-pdk-ci/ihp-sg13cmos5l`), not from a datasheet on the web.

### 3.1 The candidates

| macro | words × bits | ports | LEF size (µm) | area (µm²) | availability |
|---|---|---|---|---|---|
| `RM_IHPSG13_1P_64x64_c2_bm_bist` | 64 × 64 | 1 | 784.48 × 64.36 | 50 489.13 | lef, gds, cdl, verilog, lib (3 corners), doc |
| `RM_IHPSG13_1P_256x32_c2_bm_bist` | 256 × 32 | 1 | 416.64 × 118.78 | 49 488.50 | same |
| `RM_IHPSG13_1P_512x32_c2_bm_bist` | 512 × 32 | 1 | 416.64 × 191.34 | 79 719.90 | same |
| `RM_IHPSG13_1P_1024x32_c2_bm_bist` | 1024 × 32 | 1 | 416.64 × 336.46 | 140 182.69 | same |
| `RM_IHPSG13_2P_64x32_c2` | 64 × 32 | 2 | 702.83 × 74.87 | 52 620.88 | same, **and no BIST pins** |
| `RM_IHPSG13_2P_256x32_c2_bm_bist` | 256 × 32 | 2 | 702.83 × 136.97 | 96 266.63 | same |
| `RM_IHPSG13_2P_512x32_c2_bm_bist` | 512 × 32 | 2 | 685.49 × 219.77 | 150 650.14 | same |

### 3.2 The mapping onto this design

The design needs **4 engines × 64 words × 32 bits = 8 192 bits**, with **two read ports per engine** (`instr_mem[pc]` and `instr_mem[pc+1]`) and **one write port** (the host loader).

| candidate | how it maps | macros | macro area | verdict |
|---|---|---|---|---|
| `RM_IHPSG13_1P_64x64_c2_bm_bist` | one per engine; 32 of the 64 bits used | 4 | 201 956 µm² | **wastes half of every macro.** Rejected. |
| `RM_IHPSG13_2P_64x32_c2` | one per engine; port A = fetch, port B = aux fetch | 4 | 210 484 µm² | **exact fit on width and depth, 2 ports for 2 read ports, 1 write port.** Best candidate. |
| `RM_IHPSG13_2P_64x32_c2`, 2 engines per macro | port A/B for one engine, both ports for the second — but then only ONE read port per engine | 2 | 105 242 µm² | **rejected: loses the `pc+1` fetch.** |
| `RM_IHPSG13_1P_256x32_c2_bm_bist` | one macro for all four engines | 1 | 49 489 µm² | **rejected: one port, four engines.** |
| `RM_IHPSG13_2P_256x32_c2_bm_bist` | one macro for all four engines, 2 ports each pair | 2 | 192 533 µm² | Possible: 2 engines per macro, one port per engine — **loses the `pc+1` fetch** unless the aux word is fetched a cycle later. |
| `RM_IHPSG13_1P_512x32_c2_bm_bist` | one macro for all four engines | 1 | 79 720 µm² | **rejected: one port.** |

### 3.3 Area accounting — does it fit?

This is the load-bearing question, because the die is at **98.6 % utilisation** (1 208 170 / 1 225 260 µm²).

**What the macro route FREES:**

| freed | µm² | source |
|---|---|---|
| 8 192 instruction-memory flip-flops | 401 326 | 8192 × 48.99 |
| the read mux (8 388 `mux2_1`) | 152 158 | 8388 × 18.14 |
| **total freed** | **553 484** | |

**What the macro route COSTS:**

| cost | µm² | source |
|---|---|---|
| 4 × `RM_IHPSG13_2P_64x32_c2` | **210 484** | 4 × 52 620.88 |
| macro pin cells (the LEF `USE POWER`/`USE GROUND` pins are inside the macro's own SIZE — no extra area) | 0 | LEF rects are within `SIZE 702.83 BY 74.87` |
| **total cost** | **≈ 210 484** | |

**Net area: −343 001 µm².** The design goes from 1 208 170 µm² of instance area to **997 686 µm² — about 81.4 % of the die area**, with 343 000 µm² of headroom for the rest of the design.

**This headroom is the design's second lever.** With ~343 000 µm² freed, the die can stop being exactly the 8×4 boundary, or the memory can be made deeper (which the endgame wants: `i2c_tx.asm` is 101 words and `spi_tx.asm` is 80 words, and **neither fits the current 64-word memory** — `docs/ENDGAME.md`).

**But this area accounting is a MODEL, not a measurement.** §7 requires the number to be measured.

### 3.4 Macro placement and the die shape

A `RM_IHPSG13_2P_64x32_c2` is 702.83 × 74.87 µm. Four of them side by side is 2 811 × 74.87 µm — **wider than the 1 724 µm die**. They must be stacked, or rotated (`SYMMETRY X Y R90`), or two placed per row.

Rotated 90°, a macro is 74.87 × 702.83 µm — 702.83 µm tall against a 710.64 µm die height. **That does not fit** (the die is 710.64 µm tall including a 3.78 µm top margin and a 3.78 µm bottom margin → ~703 µm of core height, and the macro is 702.83 µm, leaving no room for the core margin).

**So the macros must be placed un-rotated**, 702.83 µm wide each, in a column or a 2×2 arrangement within the 1 724.16 × 710.64 µm die:

- **2×2 arrangement**: 2 × 702.83 = 1 405.66 µm wide (fits in 1 724.16), 2 × 74.87 = 149.74 µm tall (fits easily). Leaves ~318 µm of width and ~560 µm of height free.
- **4 in a column**: 4 × 74.87 = 299.48 µm tall, 702.83 µm wide.

Both fit. **2×2 is recommended** because it leaves a contiguous band of free core for the rest of the design.

**The placement must be explicit, not left to the router.** LibreLane's `Odb.ManualMacroPlacement` step (step 17 in this flow's step list, `runs/wokwi/17-odb-manualmacroplacement`) reads `MACRO_PLACEMENT_CFG` (deprecated) or the `MACROS` config object. The `MACROS` object is the modern form (`librelane/config/variable.py:121` `class Macro`, with `gds`, `lef`, `instances`, `nl`, `spef`, `lib`, `spice`, `sdf` fields).

### 3.5 The macro's power pins — a real, named requirement

Every macro LEF in this library carries **three** power pins, not two:

| pin | `USE` | rect in `RM_IHPSG13_2P_64x32_c2.lef` |
|---|---|---|
| `VSS!` | GROUND | (683.425, 0) – (687.845, 74.87) |
| `VDD!` | POWER | (692.265, 0) – (696.685, 47.045) |
| `VDDARRAY!` | POWER | (692.265, 53.41) – (696.685, 74.87) |

**`VDDARRAY` is the memory-array supply and is separate from `VDD` (the support-logic supply).** Both must be connected to the chip's `VPWR` and `VDD` must be connected to `VGND` — but the two are different nets inside the macro.

The FAQ's own SRAM guidance is explicit on this: *"IR-drop must show all VPWR/VGND connected."* And this repo's precheck requires power pins to be at least 2.1 µm wide (`src/config.json` `PDN_VWIDTH: 2.1`) and within 10 µm of the die edge.

**The macro's own VDD/VDDARRAY/VSS pins are 4.42 µm and 4.34 µm wide rects inside the macro — they are NOT the chip's power pins.** They must be wired to the chip's `VPWR`/`VGND` nets by the flow. **Whether the existing `FP_PDN_MULTILAYER = 0` single-layer Metal4 vertical grid reaches into a macro's power pins is a MEASUREMENT, not an assumption.** §7 requires it.

### 3.6 The macro's mandatory control pins

From the datasheet and the Verilog model:

| pin | requirement | source |
|---|---|---|
| `A_DLY` (and `B_DLY`) | **must be tied to `1'b1`** | datasheet: *"IMPORTANT: Input port \*_DLY must always be tied to '1'."*; the Verilog model has a simulation-only check that `$stop`s if it is not 1 |
| `A_MEN` | memory enable — when 0 the memory is deactivated | datasheet operation table |
| `A_REN` | read enable | datasheet operation table |
| `A_WEN` | write enable | datasheet operation table |
| `A_BIST_EN` (BIST variants only) | **must be tied to 0** to use the normal address path | datasheet: *"When A_BIST_EN is disabled A_ADDR is used as address input."* |

The `RM_IHPSG13_2P_64x32_c2` (the **non-BIST** variant) has **no BIST pins** — its pin list is exactly `A_ADDR[5:0]`, `A_DIN[31:0]`, `A_DOUT[31:0]`, `A_MEN`, `A_REN`, `A_WEN`, `A_CLK`, `A_DLY` and the same for B, plus `VDD`, `VDDARRAY`, `VSS`.

**This is a further reason to prefer `RM_IHPSG13_2P_64x32_c2`**: the BIST variants carry 8 extra pins per port (`A_BIST_DIN[31:0]`, `A_BIST_BM[31:0]`, `A_BIST_ADDR`, `A_BIST_MEN`, `A_BIST_REN`, `A_BIST_WEN`, `A_BIST_CLK`, `A_BIST_EN`) that must all be tied off, and each tied-off pin is a routing net and a possible open-net DRC/antenna finding.

**The `A_DLY` check is a simulation landmine**: the macro's Verilog model `initial` block calls `$stop` if `A_DLY !== 1'b1`. A gate-level or RTL simulation that forgets this tie **stops the simulator**. This is specified explicitly in §5.3.

### 3.7 The library and model integration

| artefact | path in the PDK | how it enters the flow |
|---|---|---|
| LEF | `libs.ref/sg13cmos5l_sram/lef/RM_IHPSG13_2P_64x32_c2.lef` | `EXTRA_LEFS` |
| GDS | `libs.ref/sg13cmos5l_sram/gds/RM_IHPSG13_2P_64x32_c2.gds` | `EXTRA_GDS` (also via the `MACROS` object) |
| Verilog model | `libs.ref/sg13cmos5l_sram/verilog/RM_IHPSG13_2P_64x32_c2.v` | `EXTRA_VERILOG_MODELS`; `FUNCTIONAL` is defined to select the behavioural branch |
| behaviour | `libs.ref/sg13cmos5l_sram/verilog/RM_IHPSG13_2P_core_behavioral_ideal.v` | included by the `FUNCTIONAL` branch of the model |
| Liberty (3 corners) | `libs.ref/sg13cmos5l_sram/lib/RM_IHPSG13_2P_64x32_c2_{slow_1p08V_125C,typ_1p20V_25C,fast_1p32V_m55C}.lib` | `EXTRA_LIBS` |
| CDL | `libs.ref/sg13cmos5l_sram/cdl/RM_IHPSG13_2P_64x32_c2.cdl` | `EXTRA_CDLS` (for LVS) |

**All six LibreLane config keys are confirmed present in the installed LibreLane 3.1.0rc1** (verified inside `tt-ci-repro:full` at `/usr/local/lib/python3.11/site-packages/librelane/config/flow.py:395-424`): `EXTRA_LEFS`, `EXTRA_VERILOG_MODELS`, `EXTRA_SPICE_MODELS`, `EXTRA_CDLS`, `EXTRA_LIBS`, `EXTRA_GDS` (with `EXTRA_GDS_FILES` as the deprecated name).

**The corner naming differs from the stdcell library.** The SRAM liberty files are `slow_1p08V_125C`, `typ_1p20V_25C`, `fast_1p32V_m55C`; the stdcell liberty files are `slow_1p08V_125C`, `typ_1p20V_25C`, `fast_1p32V_m40C`. **`m55C` vs `m40C`** — the SRAM fast corner is at −55 °C, the stdcell fast corner at −40 °C. **Whether the flow's corner machinery can pair a `m55C` SRAM library with a `m40C` stdcell library is a MEASUREMENT.** If it cannot, the SRAM must be characterised at `m40C` by the flow's own re-characterisation, or the STA must be told to use the SRAM's `m55C` lib for the SRAM's corners only. **This is a named risk: RISK R2-A.**

**There is no `spice/` directory in the SRAM library** (`ls libs.ref/sg13cmos5l_sram/` → `cdl doc gds lef lib verilog`). The `EXTRA_SPICE_MODELS` key therefore has **no SRAM entry**; LVS uses the CDL.

### 3.8 What the macro does NOT give us

Three things the plan's framing might imply but which the macro does not provide:

1. **It does not fix the `pc` register's own path.** `pc[5]` still crosses the die to reach the macro's `A_ADDR` pin. **It is much shorter** (the macro is a fixed rectangle, so the PC reaches the macro's address pin over at most ~700 µm, and if the macro is placed adjacent to the engine that is ~100 µm), but it is not zero. **The macro must be placed CLOSE to its engine** — that is a placement constraint, not an afterthought.
2. **It does not remove the write path.** The host loader writes one word per host cycle; the macro's write port is synchronous, so a write takes one cycle to land. The loader already commits one word per cycle (`src/pio.sv:611-612`), so this is compatible — but it must be checked against the loader's back-to-back write cadence.
3. **It does not make the memory deeper for free.** Deeper memory means a wider PC (`PC_W`), a bigger `WORDS`, a wider `host_instr_idx` register, and — importantly — **the assembler must be able to emit programs longer than 64 words** (`tools/jas.py` `encode_target` currently hard-caps the target at `0x3F`, and `src/pio.sv` comments say *"the program counter is six bits wide"*). **The `PC_W` widening is a change to `tools/jas.py` and to the host protocol, and it is a separate unit from this one.**

---

## 4. The specified design (branch S1 — the recommended invocation)

### 4.1 The scope boundary

**This unit owns the instruction-memory RTL module(s) under `src/` and its own docs file.** It does **not** own:

- `src/config.json` — owned by units 1/2 (the CLOCK_PERIOD relaxation)
- `.github/workflows/` — owned by units 5/6 (the custom_gds submission path)
- `tools/jas.py` — the assembler, needed only if `PC_W` changes (§3.8 item 3), which is **out of scope** for the timing fix
- `programs/*.asm` — the example programs

**If the macro route is invoked with the SAME 64-word depth**, none of the assembler or host-protocol changes are needed. `PC_W` stays 6, `WORDS` stays 64, the host protocol is untouched. **That is the smallest change that can work, and it is what this spec specifies.**

### 4.2 The module structure

The current instruction memory is declared *inside* the per-engine generate block (`src/pio.sv:436`), with the comment:

> *"Everything the engine owns lives here, as plain locals of this generate instance. Each one therefore has exactly one driver, which is what lets Yosys map the instruction memory to flip-flops instead of dropping it as multiply-driven."*

**This locality is load-bearing and must be preserved.** A macro instantiated outside the generate block would have its address/data ports driven by a mux over four engines — recreating the cross-die mux the change is meant to remove, one level up.

**Therefore: one macro instance per engine, instantiated inside the per-engine generate block**, exactly where `instr_mem` lives today.

### 4.3 The specified per-engine memory wrapper

The synthesis unit creates a new module, e.g. `src/instr_mem_sram.sv`, and instantiates it inside `g_engine`:

```
module instr_mem_sram #(
    parameter int ADDR_W  = 6,      // 64 words
    parameter int DATA_W  = 32,
    parameter int MACRO   = "RM_IHPSG13_2P_64x32_c2"
) (
    input  wire                 clk,
    input  wire                 rst_n,
    // the host write port
    input  wire                 wr_en,
    input  wire [ADDR_W-1:0]    wr_addr,
    input  wire [DATA_W-1:0]    wr_data,
    // the engine's read ports
    input  wire                 rd_en,
    input  wire [ADDR_W-1:0]    rd_addr,   // the PC
    output wire [DATA_W-1:0]    rd_data    // one cycle later
);
```

with `RM_IHPSG13_2P_64x32_c2` instantiated as:

- **port A** = the engine's fetch port: `A_ADDR = rd_addr`, `A_REN = rd_en`, `A_MEN = 1'b1`, `A_WEN = 1'b0`, `A_CLK = clk`, `A_DLY = 1'b1` (**mandatory**)
- **port B** = the engine's auxiliary-word port: `B_ADDR = rd_addr + 1`, `B_REN = rd_en`, `B_MEN = 1'b1`, `B_WEN = 1'b0`, `B_CLK = clk`, `B_DLY = 1'b1` (**mandatory**)
- **the write port** = port A when the host writes: `A_WEN = wr_en`, `A_DIN = wr_data`, `A_ADDR = wr_addr`, `A_MEN = 1'b1`, `A_REN = 1'b0`. **The write shares port A with the fetch** — which is legal, because the host loader writes one word at a time while the engine may be running.

  **This sharing is a conflict that must be specified, not glossed:** the macro's operation table says *"Both ports operate independently from each other, there is no conflict handling included."* — that is about A vs B. **A write on port A and a read on port A in the same cycle are the same port, so the write wins** (the behavioural model: `if (MEN && WEN) mem <= DIN; else if (MEN && REN) dout <= mem[addr]`). The consequence is that **a host write to the instruction memory while the engine is running makes that cycle's fetch return the OLD word** (the write is not visible until the next cycle). This is acceptable *only if* the host does not write an instruction the engine is currently executing — and the host protocol already establishes that: the loader writes before the engine is enabled.

### 4.4 The cycle-accounting change (the heart of S1)

**This is the specification's central decision, and it is stated as a rule the synthesis unit must implement.**

The macro's read data arrives **one clock edge after** the address is presented. The flip-flop version's read is combinational. So:

| | flip-flop (today) | macro (proposed) |
|---|---|---|
| `ir` (the instruction being executed) is valid | in the same cycle the PC holds the address | **one cycle after** |
| `aux_word` (the auxiliary word at `pc+1`) is valid | in the same cycle | **one cycle after** |
| engine issues | one instruction per clock | **one instruction per two clocks**, unless the pipeline is filled |

**The re-expression rule:**

> **R-S1.** The engine's *execution* clock remains one instruction per clock, and the fetch is pipelined one deep, **but the PC is advanced into a separate "next-PC" register at the same edge the instruction is fetched**, so the pipeline is continuously fed.

Concretely, the engine gains:

```
fetch_addr_q    // the address currently in the macro
fetch_valid_q   // the macro output holds a word fetched from fetch_addr_q
```

and the engine's combinational `ir` becomes `fetch_data_q` (the registered macro output), valid when `fetch_valid_q`.

**The critical consequence, stated honestly:** with a 1-deep pipeline, the PC that *selects* the next instruction and the PC that *executes* are different registers, and **a jump target is not known until the jump has been fetched**. So:

> **The pipeline must be flushed on every taken jump and every host PC write.** A flush costs one cycle.

**And that one cycle is protocol-visible.**

**Therefore the specification must say what the assemblyer's programs must change, and the answer is:**

> **R-S1-2 (the DELAY compensation).** Because the engine's fetch pipeline can present a one-cycle bubble at a jump boundary, **every JUMP instruction in every program must be given a DELAY of +1** relative to its current value — *unless* the bubble is eliminated by the S2 mechanism in §4.5.

**This is exactly the kind of change that violates I-1 in its naive form, and the specification resolves it as follows:**

> **I-1 restated (protocol-behaviour invariance).** The *observable protocol waveform* — the sequence of pin levels and the intervals between them, measured in **clock cycles** — must be identical before and after the change, **for every program in `programs/` and for the cocotb test programs**.

> **The DELAY compensation is a change to the PROGRAM, not to the chip's cycle accounting.** The chip's cycle accounting (one instruction per clock) is preserved exactly; only the *program* is re-expressed so that the total number of cycles between two protocol-visible events is unchanged. **The re-expression must be verified, not assumed**, and the verification is: run each program before and after, capture the pin waveform, and compare the **cycle-indexed** waveform.

**This is the honest cost of the SRAM route: it is a program-level change, and it must be checked cycle-by-cycle.**

### 4.5 The alternative, S2 — the zero-bubble pipeline (higher risk, better I-1)

**S2 keeps the program's cycles identical without re-expressing the programs.** It requires the fetch pipeline to be **continuously valid** and to be **refilled without a bubble** after a jump.

A 1-deep pipeline cannot do this (the target is only known when the jump is decoded, one cycle after the jump's address is presented). **A 2-deep pipeline can**, if the engine speculatively fetches both `pc` and `pc+1` — which it needs to anyway, for the auxiliary word.

**But a 2-deep pipeline needs the macro to supply two words per cycle, and the `RM_IHPSG13_2P_64x32_c2` has exactly two ports** — port A for `pc`, port B for `pc+1`. **That is the same two ports S1 uses.** So a 2-deep pipeline cannot be built from this macro; it would need a macro with 4 ports (not in this library) or two macros per engine.

**Conclusion:** S2 is **not achievable** with the PDK's macros at this depth. **S1 is the specified design**, with the DELAY compensation as its price.

**An honest alternative that avoids the re-expression entirely — and this one should be evaluated by the synthesis unit before anything else:**

> **S3 — change the macro's read latency into the engine's *existing* structure by removing the auxiliary-word port.**
>
> The auxiliary word at `pc+1` is only needed for instructions with the AUX bit set (`has_aux`). **For instructions without AUX, only `pc` is fetched.** If the auxiliary word were fetched from a *second cycle* rather than a second port, the macro would need only ONE port — and then **two engines could share one macro**, or one macro could serve all four engines at 256 words.
>
> The cost: the auxiliary word would be unavailable in the cycle the instruction executes, so the side-set decode (which reads `aux_word[29:15]`) would be one cycle late. **The side-set must be captured at the moment the instruction executes** — this repo's own comments make that explicit:
>
> > *"The side-set is REGISTERED, not decoded combinationally from the instruction the program counter points at. … A UART transmitter built on that drives every bit one instruction late — and a protocol that is one instruction late is a protocol that does not work."* (`src/pio.sv:78-88`)
>
> So the auxiliary word **cannot** be a cycle late. **S3 is rejected.**

**S1 stands as the specified design.** S2 and S3 are recorded as rejected, with the reason.

### 4.6 The port-sharing conflict between the fetch and the write

Stated as a requirement, because it is a real hazard:

> **R-S1-3.** The host instruction write and the engine's fetch share macro port A. **The host must not write an instruction word that the engine is executing in the same cycle.** The existing protocol already guarantees this (the loader writes before `HR_ENABLE`), and the specification requires the synthesis unit to **assert** it rather than assume it: the write port must be disabled (`A_REN = 0`) on a write cycle, so a write cycle simply does not fetch — and the engine must hold for that cycle.

### 4.7 The reset behaviour — a named regression risk

**Today**, the instruction memory resets to `INSTR_NOP`:

```verilog
for (int w = 0; w < WORDS; w++) begin
    instr_mem[w] <= INSTR_NOP;        // src/pio.sv:607
end
```

with the comment:

> *"The instruction memory is reset to NOP, so an engine that is enabled before its program is loaded executes nothing rather than executing undefined instructions."*

And the cocotb test `test_reset_gives_a_known_state` asserts exactly this:

> *"An ASIC's flops do not start at zero, so the reset has to put every piece of state somewhere deliberate. The engine's instruction memory in particular must be NOP: an engine that is enabled before its program is loaded must execute nothing rather than execute undefined instructions."* (`test/test.py:139-146`)

**An SRAM macro CANNOT be reset to a pattern by the normal reset.** The library has no reset pin. A BIST macro has a BIST mode that can write a pattern, but **`RM_IHPSG13_2P_64x32_c2` has no BIST at all.**

**So the macro's contents after power-up are undefined.** The requirement must be met differently:

> **R-S1-4 (the reset requirement).** The engine must not execute an instruction word it has not had written by the host. **This must be enforced in the engine, not in the memory.**
>
> Concretely: the engine's `enabled` bit must not be set until the host has loaded a program, and the engine must treat an unwritten word as NOP. **The only way to guarantee "an unwritten word is NOP" with an unresettable SRAM is to make the unwritten word unreachable** — which requires either (a) a "program loaded" flag the host sets, or (b) an initialising sweep of the whole memory by the host at load time.

**Option (b) is the honest one and it is cheap:** the host already writes every word it needs; it can also write NOP to every word it does not. The loader writes 64 words; writing 64 NOPs first is 64 more host cycles. **The spec requires the loader to zero-fill**, and requires the cocotb test to be updated to match (the test currently relies on the *chip* zero-filling at reset).

**This is a real behavioural change to the chip's contract and it must be recorded in `docs/ARCHITECTURE.md` and in the test.**

---

## 5. The verification specification

### 5.1 The existing tests that must still pass

| test | file | what it proves |
|---|---|---|
| `test_reset_gives_a_known_state` | `test/test.py:139` | reset state; **needs updating** per §4.7 |
| `test_a_program_drives_the_protocol_pin` | `test/test.py:161` | a loaded program produces the described waveform |
| `test_a_different_program_gives_a_different_waveform` | `test/test.py:225` | reprogrammability |
| `test_the_engine_does_not_run_before_it_is_enabled` | `test/test.py:279` | the enable discipline |
| `test_disabling_the_engine_stops_the_pins` | `test/test.py:313` | the pin release on disable |
| `test_jas.py` | `test/test_jas.py` | the assembler's encoding |
| `tools/check_asm_rtl.py` | `tools/` | the assembler and the RTL agree |

### 5.2 The cycle-invariance check — the test this change needs and does not have

**No existing test compares the pin waveform before and after a change.** The SRAM change is exactly the kind of change that needs one.

**Specified new check (S1 only):**

> **V-S1 (cycle-indexed waveform invariance).** Capture the protocol pin's level on every clock edge, for every program in `programs/`, before and after the change. The two captures must be **identical, cycle by cycle**, except for the explicitly-compensated jump boundaries documented per program.

This is implementable as a cocotb test that loads the program, runs it for N cycles, and records `(cycle, pin_level)` tuples; the "before" capture is the committed baseline.

**Where the baseline comes from:** the current RTL at commit `d900a249`, with the cocotb test extended to dump the waveform. **The baseline must be captured BEFORE the RTL is changed** — that is the first step of the synthesis unit.

### 5.3 The `A_DLY` simulation landmine

The macro's Verilog model contains:

```verilog
`ifndef SYNTHESIS
    initial begin
      #0;
      if (A_DLY !== 1'b1) begin
        $display("%m ERROR: A_DLY must be tied to 1'b1 (saw %b) at time %0t.", A_DLY, $time);
        $stop;
      end
    end
    always @(A_DLY) begin
      if (A_DLY !== 1'b1) begin
        $display("%m ERROR: A_DLY must remain 1'b1 (observed %b) at time %0t.", A_DLY, $time);
        $stop;
      end
    end
`endif
```

**A missing `A_DLY` tie stops the simulator.** The spec requires:
- `A_DLY` and `B_DLY` tied to `1'b1` **at the instantiation site**, with the tie visible in the RTL source (not hidden in a wrapper).
- The gate-level simulation (`test/run_gate_level_sim.sh`) and the RTL simulation to both pass with the macro model linked in.

**Linking the model:** the model is `libs.ref/sg13cmos5l_sram/verilog/RM_IHPSG13_2P_64x32_c2.v`; the behavioural branch needs `FUNCTIONAL` defined and `RM_IHPSG13_2P_core_behavioral_ideal.v` in the include path.

### 5.4 The gate-level simulation

`test/run_gate_level_sim.sh` runs on the post-synthesis netlist. With a macro in the design, the netlist contains a `RM_IHPSG13_2P_64x32_c2` instance. **The gate-level simulation must link the macro's Verilog model** — otherwise the macro is a black box and the simulation either fails to elaborate or passes vacuously.

**This is a named requirement: the gate-level sim's cell-model list must gain the SRAM model, and a passing gate-level sim must be demonstrated to actually exercise the macro** (e.g. the macro's `A_DOUT` is non-constant in the waveform).

---

## 6. The flow integration specification

### 6.1 The config changes (if invoked)

These are **`src/config.json` / `src/user_config.json` changes** — which the plan assigns to **other units**. **This spec therefore does NOT own them and does not make them.** It records what they would have to be, so the plan can decide ownership.

| key | value | why |
|---|---|---|
| `EXTRA_LEFS` | `+ libs.ref/sg13cmos5l_sram/lef/RM_IHPSG13_2P_64x32_c2.lef` | the macro's geometry for OpenROAD |
| `EXTRA_GDS` | `+ libs.ref/sg13cmos5l_sram/gds/RM_IHPSG13_2P_64x32_c2.gds` | the macro's geometry for KLayout |
| `EXTRA_VERILOG_MODELS` | `+ libs.ref/sg13cmos5l_sram/verilog/RM_IHPSG13_2P_64x32_c2.v` (+ the behavioural file) | simulation + LVS |
| `EXTRA_LIBS` | `+ libs.ref/sg13cmos5l_sram/lib/RM_IHPSG13_2P_64x32_c2_{slow_1p08V_125C,typ_1p20V_25C,fast_1p32V_m55C}.lib` | STA |
| `EXTRA_CDLS` | `+ libs.ref/sg13cmos5l_sram/cdl/RM_IHPSG13_2P_64x32_c2.cdl` | LVS |
| `MACROS` | the `Macro` object: `gds`, `lef`, `instances` (4 instances, one per engine) | macro placement and STA |

**The paths are PDK-relative** (`$PDK_ROOT/ihp-sg13cmos5l/libs.ref/sg13cmos5l_sram/...`), not repo-relative. The PDK tree in use is `/home/node/.jaisiu/workspace/tt-pdk-ci/ihp-sg13cmos5l` (host: `/home/piotro/.jaisiu/workspace/tt-pdk-ci/ihp-sg13cmos5l`).

### 6.2 The macro placement

`Odb.ManualMacroPlacement` (step 17) is **skipped when no macros are configured**. With four macros it must be given explicit positions.

**Recommended 2×2 layout** (from §3.4), in a 1 724.16 × 710.64 µm die with the existing 6× / 1× site margins:

| instance | x | y | orientation | size (µm) |
|---|---|---|---|---|
| `u_pio.g_engine[0].u_instr_mem` | to be determined by the synthesis unit | | N | 702.83 × 74.87 |
| `u_pio.g_engine[1].u_instr_mem` | | | N | |
| `u_pio.g_engine[2].u_instr_mem` | | | N | |
| `u_pio.g_engine[3].u_instr_mem` | | | N | |

**Constraint C-PLACE-1:** each macro must be placed **adjacent to the logic that drives its `A_ADDR`** (its engine's `pc` register), because `pc[5]` crossing the die is the very path being fixed. A macro placed on the far side of the die from its engine re-creates the problem it is meant to solve.

**Constraint C-PLACE-2:** the macro's power pins (`VDD`, `VDDARRAY`, `VSS`) are on the **right edge** of the macro (`x ≈ 683–697 µm` of a 702.83 µm-wide macro). **The macros must be placed so that their power-pin edge faces the power grid**, or the grid cannot reach them. With a 2×2 layout, placing all four macros **right-aligned** puts their power pins in a common vertical band — which is where the Metal4 vertical stripes are.

### 6.3 The steps that will change behaviour

| step | what changes | risk |
|---|---|---|
| `06-yosys-synthesis` | the macro becomes a black box; the `mem2reg` warning (`Replacing memory \g_engine[N].instr_mem with list of registers`, `src/pio.sv:607`) **disappears** | none — this is the point |
| `11-openroad-checkmacroinstances` | now non-empty | the checker validates macro instances against the LEF |
| `13-openroad-floorplan` | the die area must fit four macros | §3.3, §3.4 |
| `15-odb-checkmacroantennaproperties` | the macro's own pins are checked for antenna | the tied-off BIST pins of a BIST variant would be flagged; **another reason for the non-BIST variant** |
| `17-odb-manualmacroplacement` | now runs | §6.2 |
| `21-openroad-generatepdn` | the PDN must reach into the macros | §3.5 |
| `72-netgen-lvs` / `73-checker-lvs` | the macro's CDL is compared | the macro's internal cell names must match the CDL |
| `74-checker-setupviolations` | **the number this whole unit exists for** | §7 |

### 6.4 The LVS requirement

The FAQ's SRAM guidance names LVS explicitly. The CDL subcircuit names are **not** the same as the LEF macro name — for `RM_IHPSG13_2P_64x32_c2.cdl` the top subckt is `RM_IHPSG13_64x32_c2_1P_BITKIT_CORNER`. **The netgen setup must know the mapping between the GDS/LEF macro and the CDL subckt.** This repo already has `tools/run_lvs_comparison.sh` and `docs/LVS-RUN.md` for exactly this kind of work.

---

## 7. The measurement specification (if invoked)

### 7.1 What must be measured, and where the number comes from

**The number is `timing__setup_vio__count__corner:nom_slow_1p08V_125C` from `runs/<tag>/final/metrics.json`.**

**The gate is closed only at exactly 0.** Any other number is not a pass.

**The other gates, which must not regress**, from the 17 ns baseline (`runs/wokwi/final/metrics.json`):

| gate | baseline | required after |
|---|---|---|
| `timing__setup_vio__count__corner:nom_slow_1p08V_125C` | 151 | **0** |
| `timing__hold_vio__count` | 0 | **0** |
| `route__drc_errors` | 0 | 0 |
| `design__power_grid_violation__count` | 0 | 0 |
| `design__disconnected_pin__count` | 1 | ≤ 1 (**must not grow** — see below) |
| `antenna__violating__nets` | 1 | ≤ 1 |
| `design__instance__area` | 1 208 170 µm² | **< 1 208 170** (the model predicts ≈ 997 686) |
| `design__die__area` | 1 225 260 µm² | unchanged (the die is the 8×4 boundary) |
| `ir__drop__worst` | 0.000509 | ≤ 0.000509 |

**The `disconnected_pin` count is a named risk.** The baseline already has **1** disconnected pin. Four macros each with three power pins, and a macro whose power pins are connected to `VPWR`/`VGND` — **if a macro's `VDDARRAY` is not connected, the precheck or the IR-drop check will find it.** RISK R3-A.

### 7.2 How the run is executed

**On the host, via the documented path.** The GDS flow MUST NOT run in this container — the gateway blocks EDA commands in `exec`.

```
ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
    -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
    piotro@172.17.0.1
cd /home/piotro/.jaisiu/workspace/tt-jane-street
bash tools/run_flow_on_host.sh <label>
```

**But there is a live measurement in flight that this unit must not collide with.** At 09:53 UTC the 25 ns measurement run was at `06-yosys-synthesis` in the **isolated** copy `~/.jaisiu/flow-reruns/t25ns` (host), launched by the flow-rerun unit. **The shared tree's `runs/wokwi` still holds the 17 ns baseline** — and `tt_tool`'s `harden()` does `shutil.rmtree("runs/wokwi")`, which would **destroy the 17 ns baseline metrics**.

**Therefore: the SRAM run MUST use an isolated copy too**, of the same shape as the one the flow-rerun unit built, with its own run directory. The baseline `runs/wokwi/final/metrics.json` must be preserved verbatim.

**The baseline is already backed up on the host** — `runs/_baseline_backup_17ns/metrics.json` and `runs/_baseline_17ns_full/final/metrics.json` both exist at `/home/piotro/.jaisiu/workspace/tt-jane-street/runs/` (verified 09:52 UTC, same mtime as the original `runs/wokwi/final/metrics.json`, 1798422538).

### 7.3 The run order, if invoked

The order matters, because each step's output is the next step's input, and because a failure at any step must be attributable.

| # | step | output that must be recorded |
|---|---|---|
| 0 | capture the cycle-indexed waveform baseline from the current RTL | §5.2's baseline capture |
| 1 | extend the cocotb test to dump the waveform; run it on the unmodified RTL | the baseline file |
| 2 | change the RTL: `src/pio.sv` + a new `src/instr_mem_sram.sv` | the diff |
| 3 | add the macro models to the simulation | — |
| 4 | run the RTL cocotb suite (`tools/run_rtl_test_local.sh` / `tools/run_tests_local.sh`) | pass/fail per test |
| 5 | run the **cycle-invariance check** (§5.2) | the comparison result — **this is the gate on the change itself** |
| 6 | re-express `programs/*.asm` for the DELAY compensation (§4.4) and re-run the assembler tests | the diff |
| 7 | run the gate-level sim (`test/run_gate_level_sim.sh`) | pass/fail, **with proof the macro was exercised** |
| 8 | host flow run (`tools/run_flow_on_host.sh <label>`) on an isolated copy | `runs/<tag>/final/metrics.json` |
| 9 | read the metrics | **the exact `setup_vio` count** |
| 10 | write `docs/sram-macro-contingency.md` | the number, the timestamp, the run tag |

### 7.4 What must be written into `docs/sram-macro-contingency.md`

The file is the deliverable of both branches. It must contain, in this order:

1. **The branch taken and why** — the measured `setup_vio` number at the relaxed period, with its source file and timestamp.
2. **If branch A (not invoked):** the literal sentence *"not invoked"*, the exact number, and a statement that no RTL was changed. **Plus:** the recommendation to use the freed area for the deeper memory that `docs/ENDGAME.md` asks for.
3. **If branch B (invoked):** the macro chosen and why (§3.2's table), the measured `setup_vio` count from the re-run, every other gate's number against the baseline (§7.1's table), the cycle-invariance check's result, the test results, and the run tag and timestamp.
4. **The explicit statement** that the gate is closed **only** at exactly 0.

---

## 8. The two branches, stated as the decision the synthesis unit executes

### Branch A — NOT INVOKED — **TAKEN** ✅

**Trigger:** the relaxed-clock host run (unit 4) measures `timing__setup_vio__count__corner:nom_slow_1p08V_125C == 0`.

**Measured: 0** (2026-12-28 13:01 UTC, `57-openroad-stapostpnr/state_out.json` on the host — see
§0a). **This branch was executed.** All four actions below were carried out: the measured number is
recorded in §0a; **no RTL was changed**; the recommendation to use the freed area for a deeper
instruction memory is recorded in §0a and in §3; and the macro library's availability and the
measured area model are recorded in §3.

**Action:**
1. Write `docs/sram-macro-contingency.md` recording **"not invoked"**, the exact measured number, its source file, and its timestamp.
2. **Change no RTL.** `src/pio.sv` and `src/` are untouched.
3. Record the recommendation: the SRAM route is now the route to **more instruction memory** (`i2c_tx.asm` = 101 words and `spi_tx.asm` = 80 words do not fit the 64-word memory — `docs/ENDGAME.md`), not the route to timing closure. That is a **feature** unit for a later phase, and it needs its own `PC_W`/assembler changes (§3.8 item 3).
4. Record the macro library's availability and the measured area model (§3.3) so the later unit starts from numbers rather than from a re-measurement.

### Branch B — INVOKED

**Trigger:** the relaxed-clock host run measures `setup_vio > 0`.

**Action, in order:** the §7.3 run order, with the §4 design, the §5 verification, and the §6 flow integration.

**And the synthesis unit must record, in `docs/sram-macro-contingency.md`, the finding that the SRAM route requires a program-level DELAY compensation (§4.4) — because that is the thing the plan's framing ("preserve the cycle-counted protocol bit-period semantics") does not say, and the unit that writes the implementation needs it written down before it starts.**

---

## 9. The risks, named

| id | risk | severity | mitigation | status |
|---|---|---|---|---|
| **R1-A** | the fetch pipeline's fill bubble at a jump/host-write boundary is protocol-visible | **high** | §4.4's DELAY compensation + the §5.2 cycle-invariance check as the gate on the change | **open — the spec's central risk** |
| R2-A | the SRAM liberty corners are `m55C`/`typ`/`slow` while the stdcell corners are `m40C`/`typ`/`slow` — the STA may not pair them | high | measured in step 8; if it fails, the SRAM must be characterised at `m40C` or the STA told to mix corners | **open — not yet tested** |
| R3-A | the macro's `VDD`/`VDDARRAY`/`VSS` may not be reached by the PDN (which is `FP_PDN_MULTILAYER = 0`, a single Metal4 vertical grid) | high | §6.2's C-PLACE-2 (right-align the macros) + the `design__power_grid_violation__count` and `ir__drop__worst` gates | **open** |
| R4-A | `A_DLY` tied wrongly → the macro's model `$stop`s the simulator | medium | §5.3: tie at the instantiation site, visible in the RTL | **mitigated by spec** |
| R5-A | the macro's contents are unresettable → an unwritten word is not NOP → the reset test's contract changes | medium | §4.7's zero-fill by the loader + the test update | **mitigated by spec** |
| R6-A | the freed area changes the floorplan, and the placement of 702.83 µm-wide macros is tight | medium | §3.4's 2×2 layout + C-PLACE-1/2 | **open** |
| R7-A | the LVS CDL subckt name (`RM_IHPSG13_64x32_c2_1P_BITKIT_CORNER`) does not match the LEF macro name | medium | `tools/run_lvs_comparison.sh` + `docs/LVS-RUN.md` | **open** |
| R8-A | the macro is a black box in the gate-level sim → the sim passes vacuously | medium | §5.4: prove the macro's `A_DOUT` is non-constant in the waveform | **open** |
| R9-A | the tie-off of the BIST pins (if a BIST variant were chosen) creates antenna or open-net findings | low | §3.6: choose the non-BIST `RM_IHPSG13_2P_64x32_c2` | **mitigated by spec** |
| R10-A | the host write shares port A with the fetch → a write cycle is not a fetch cycle | low | §4.6's R-S1-3 | **mitigated by spec** |

---

## 10. The decision summary for the plan

1. **The contingency is NOT invoked** if the relaxed-clock run closes the setup gate. That is the expected outcome, because the FAQ sets no target clock and the protocol's bit periods are counted in clock cycles — the clock relaxation is free and it is the first remedy.
2. **If it IS invoked**, the specified design is **S1**: one `RM_IHPSG13_2P_64x32_c2` per engine, instantiated **inside** the per-engine generate block, port A shared between fetch and write, port B for the auxiliary-word fetch, `A_DLY`/`B_DLY` tied to `1'b1`, and a **one-cycle fetch pipeline** with a documented **DELAY compensation in the programs**.
3. **The finding the plan needs:** the SRAM route is **not** a drop-in. A synchronous macro with a one-cycle read latency cannot be substituted into a zero-latency combinational read without a pipeline bubble, and the bubble is protocol-visible. **The SRAM route buys the timing margin by changing the programs, not only the chip.** Any plan text that says "replace the register file with an SRAM macro and the protocol timing is unchanged" is wrong as written, and the correction is in §4.4.
4. **The area model is favourable**: ≈ 553 000 µm² freed, ≈ 210 000 µm² spent, net **−343 000 µm²**, taking the die from 98.6 % to **≈ 81.4 %** of the die area (1 208 170 → 997 686 µm²). That headroom is itself a deliverable — it is what makes the deeper instruction memory that `docs/ENDGAME.md` asks for affordable.
5. **Every number in this document is either measured from an artefact in this repository or explicitly marked as a model.** The measured ones are cited by file. The models are: the area model (§3.3), the utilisation prediction, and the slack model from the plan. **The `setup_vio` count for the SRAM route is `not_run`** — the re-run has not been made.
6. **The branch condition was measured and it was `0`.** The contingency is **not invoked**, no RTL was changed, and the setup gate is **closed** at the relaxed 25 ns clock — with +0.672 ns of measured setup slack at the slow corner. The full measured table, the proof that the number is the one `final/metrics.json` will carry, and the one consequence that must still be dealt with (the CI's hardcoded 58.8 MHz `fmax` threshold) are in **§0a**.

---

## 11. How to check this document

```bash
cd /home/node/.jaisiu/workspace/tt-jane-street

# the baseline the whole document is measured against
python3 -c "import json;m=json.load(open('runs/wokwi/final/metrics.json'));print(m['timing__setup_vio__count__corner:nom_slow_1p08V_125C'], m['timing__hold_vio__count'], m['design__instance__area'], m['design__die__area'])"

# the instruction memory's shape
grep -n "instr_mem \[0:WORDS-1\]\|WORDS       (64)\|PC_W        =" src/pio.sv src/project.sv

# the flip-flop and mux counts, re-counted from the netlist
grep -c 'sg13cmos5l_dfrbpq_1 ' runs/wokwi/final/nl/tt_um_jane_street.nl.v
grep -c 'sg13cmos5l_mux2_1 ' runs/wokwi/final/nl/tt_um_jane_street.nl.v

# the cell areas
grep -A2 'MACRO sg13cmos5l_dfrbpq_1' ../tt-pdk-ci/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/lef/sg13cmos5l_stdcell.lef | grep SIZE
grep -A2 'MACRO sg13cmos5l_mux2_1'   ../tt-pdk-ci/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/lef/sg13cmos5l_stdcell.lef | grep SIZE

# the macro's geometry, ports, power pins and read latency
PDK=../tt-pdk-ci/ihp-sg13cmos5l/libs.ref/sg13cmos5l_sram
grep -E '^MACRO|^  SIZE' $PDK/lef/RM_IHPSG13_2P_64x32_c2.lef
grep -E '^Name|^Size|^Number of Ports|^Area' $PDK/doc/RM_IHPSG13_2P_64x32_c2.txt
grep -E 'PIN (VDD|VDDARRAY|VSS)!' -A6 $PDK/lef/RM_IHPSG13_2P_64x32_c2.lef | grep -E 'PIN |USE |RECT'
grep -n 'cell_rise' -A4 $PDK/lib/RM_IHPSG13_2P_64x32_c2_slow_1p08V_125C.lib | head -12

# the macro's mandatory DLY tie and the simulator's $stop
grep -n 'A_DLY must' $PDK/verilog/RM_IHPSG13_2P_64x32_c2.v

# the six LibreLane keys that carry the macro into the flow
ssh ... 'docker run --rm --entrypoint bash tt-ci-repro:full -c "grep -n EXTRA_ /usr/local/lib/python3.11/site-packages/librelane/config/flow.py"'
```

**No gate is claimed closed by this document.** The setup gate's status is `not_run` for the SRAM route and **151** for the 17 ns baseline.
