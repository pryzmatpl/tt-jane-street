# Timing clock relaxation — the specification, and the implemented change

**Unit:** `760f964b-bfb9-4caa-bb44-160de06bc5af` (`extract`, the specification)
· `c36b2421-4adb-45cf-b09f-67bf0e4f26ab` (`synthesize`, the implementation)
**Plan:** `60df8ab5-bf30-4688-89eb-cdb01bfac4e0` · **YouTrack:** JAISIU-5339
**Repo:** `/home/node/.jaisiu/workspace/tt-jane-street` (same bind mount as the host
`/home/piotro/.jaisiu/workspace/tt-jane-street`)
**Specification written:** 2026-12-28 10:20 UTC · **change implemented:** 2026-12-28 11:30 UTC
**Kind:** specification + implementation. `src/config.json` is **edited and committed**.

---

## 0. The one-paragraph version

The competition FAQ sets **no target clock frequency**, and this design counts
protocol bit periods in **clock cycles**, so the clock period is a free variable. The
measured worst-slack model `slack(P) = -5.4311 + (P - 17)` ns says the arbitrary
17 ns setting is the cause of the open setup gate, and 25 ns predicts **+2.569 ns**
of slack against the marginal 22.5 ns (+0.069 ns) and 23 ns (+0.569 ns) options.
**This IR specifies the change to `CLOCK_PERIOD = 25.0` (40 MHz) and the five
consequences that must land with it** — because the change alone does not close the
pipeline. Two of those consequences are measured facts that the plan did not record:
the CI gate at `.github/workflows/gds.yaml:103` **hardcodes 58.8 MHz** and will still
fail at a 40 MHz clock even with zero setup violations, and the shipped example
programs' delay constants are **hardcoded for 60 MHz**, so relaxing the clock
silently changes every protocol's bit rate by 2/3. A third, added by this review, is
a trap the plan did not anticipate at all: the flow reads a **generated,
gitignored `src/config_merged.json`**, which still says 17 ns and is not regenerated
by `tools/repro_ci_gds.sh` — so one of the repo's own repro paths would silently
keep measuring the old constraint (C5). The setup gate's status after this change is
**`not_run`** — it is not closed until a host flow re-run produces the number.

---

## 0a. WHAT LANDED — the implemented change (2026-12-28 11:30 UTC)

The specification above is now **implemented**. One file changed:

| file | change |
|---|---|
| `src/config.json` | `"CLOCK_PERIOD": 17` → **`25.0`**, and the `//` comment rewritten to carry the FAQ clause, the measured baseline numbers, the slack-vs-period table, and the `not_run` status |
| `src/project.sv`, `src/pio.sv` | **byte-identical** to `HEAD` — no RTL change, and none is needed (the RTL has no divider) |
| every other `src/` file | untouched |
| `docs/timing-clock-relaxation.md` | this document — the acceptance table in §5 now records the implemented state |

**Verified, not asserted.** A key-by-key diff of `src/config.json` against
`HEAD:src/config.json`, ignoring the `//`-prefixed comment keys, reports exactly
one changed value:

```
keys added:   set()
keys removed: set()
values changed: {'CLOCK_PERIOD': (17, 25.0)}
```

and `json.load` on the file returns `25.0` as a float. The literal is written
`25.0` rather than `25` because the acceptance criterion reads "25.0 ns"; the
two are the same value to LibreLane, which types `CLOCK_PERIOD` as `Decimal`
(`tools/lr_flow_config.py:349-354`).

**The gate is NOT closed by this change.** See §3.3 and §4: the setup gate's
status is **`not_run`**. The 25 ns host run (isolated copy
`~/.jaisiu/flow-reruns/t25ns`) was at step `46-openroad-detailedrouting` when
this change was made, so `runs/wokwi/final/metrics.json` for 25 ns does not
exist yet. The model predicts +2.569 ns of slack; a prediction is not a
measurement, and this document does not turn one into the other.

---

## 1. WHAT — the change being specified

| item | before | after |
|---|---|---|
| `src/config.json` → `CLOCK_PERIOD` | `17` (58.82 MHz) | **`25.0`** (40.00 MHz) |
| `src/config.json` → `//` (the explanatory comment) | "The CLOCK_PERIOD is 17 ns (58.8 MHz), which is what the demo board's RP2350 can supply." | rewritten to state the FAQ basis and the measured model |
| every other file under `src/` | — | **unchanged** (`src/project.sv`, `src/pio.sv` byte-identical) |
| `src/config.json` other keys | — | **unchanged** |

**The single-file rule.** `CLOCK_PERIOD` and its `//` comment are the *only* two
edits, both in `src/config.json`. `src/project.sv` and `src/pio.sv` are not touched.
The AC "no other `src/` file modified" is satisfied by construction.

**The value is written as `25.0`, and the distinction is cosmetic.** `CLOCK_PERIOD`
is typed `Decimal` in LibreLane (`tools/lr_flow_config.py:349-354`), and
`Decimal(25.0)` and `Decimal(25)` are the *same* value — `Decimal('25.0') ==
Decimal('25')` is `True`, and both print as `25.0000` in the SDC. The JSON literal
is written `25.0` because the unit's acceptance criterion reads "CLOCK_PERIOD is set
to 25.0 ns", and because the flow's own step config carries it as a float:
the running 25 ns measurement copy's `runs/wokwi/06-yosys-synthesis/config.json`
reads **`"CLOCK_PERIOD": 25.0`**, its `runs/wokwi/resolved.json` reads `25`, and the
SDC it produced reads `create_clock -name clk -period 25.0000`. **No flow behaviour
depends on which of the two literals is used** — this is stated so that nobody
later "fixes" the literal and believes they changed the constraint.

**Why 25 and not 22.5 or 23.** The model's margin over the *measurement noise* is
the reason, and the numbers are in §2. At 22.5 ns the predicted margin is
**+0.069 ns** — smaller than the difference between the flow's own post-GRT resizer
estimate and its extracted signoff STA, which `docs/TIMING-12-VIOLATIONS.md:514-538`
measures as **> 0.5 ns** ("[INFO RSZ-0098] No setup violations found" at a 0.5 ns
margin while signoff finds violations). A margin that is provably smaller than the
known disagreement between the two STA views is not a margin. 23 ns gives +0.569 ns,
which is the same order as that disagreement. 25 ns gives **+2.569 ns**, which is
about 5x it.

---

## 2. WHY — the evidence, with the citations

### 2.1 The FAQ frees the clock (verbatim, fetched 2026-12-28 09:30 UTC)

Source: <https://blog.janestreet.com/protocol-emulator-asic-competition/#faq>

> **What clock frequency should I target?**
> There's no target. Pick one that closes timing after place-and-route and meets the
> protocols you want to support. The RP2350 on the demo board generates the clock, and
> Tiny Tapeout has confirmed 60 MHz is OK.

and, on protocol speed:

> **Which protocols, and how fast?**
> … There are **no fixed speed requirements**, and standard settings (common UART baud
> rates, SPI modes 0-3, I2C at 100 and 400 kHz) are a good target.

The same fact is already recorded in this repository at `docs/ENDGAME.md:34`
("Clock: **no target**; pick one that closes timing.").

**What the FAQ does *not* say.** It says 60 MHz is OK. It does not say 60 MHz is
required, and it does not say the *silicon* must run at 60 MHz. This distinction is
load-bearing and is developed in §4.2: the silicon's timing closure and the demo
board's clock are two different things.

### 2.2 The clock is a free variable *for the silicon* — measured from the RTL

| fact | evidence |
|---|---|
| No clock divider anywhere in the RTL | `grep -n "div\|DIV\|clk_div\|prescal" src/pio.sv src/project.sv` → no hits (only a prose mention of PS/2) |
| Every register is clocked directly by `posedge clk` | `grep -c "posedge clk"` → `src/project.sv` 2, `src/pio.sv` 2 |
| Protocol timing is carried by a 16-bit `DELAY` field, counted in **clock cycles** | `src/pio.sv:176` (`localparam [31:0] DELAY_W = 16;`), `:483` (`assign delay_cnt = ir[DELAY_W+7:8];`), `:657-662` (the counter) |

So the bit period is a *number in the program*, and it is exact at any clock rate.
`info.yaml:23-28` already says so. **The silicon does not care what the period is**;
the *program* does (§4.2).

### 2.3 The measured slack model and its table

The baseline is the run that finished **2026-12-28 01:49 UTC**, measured at
`runs/wokwi/final/metrics.json` and recorded at
`docs/TIMING-12-VIOLATIONS.md:616`:

```
timing__setup_vio__count__corner:nom_slow_1p08V_125C = 151
timing__hold_vio__count                              = 0
timing__setup__wns__corner:nom_slow_1p08V_125C        = -5.431074410590906
timing__setup__tns__corner:nom_slow_1p08V_125C        = -191.0757615103208
timing__clock__fmax__corner:nom_slow_1p08V_125C       = 44.58101315290952
```

The model is the linear extrapolation of that **one** measured point:
`slack(P) = -5.4311 + (P - 17)` ns.

| clock period `P` | frequency | predicted worst setup slack | source |
|---|---|---|---|
| 17 ns | 58.82 MHz | **−5.4311 ns (MEASURED)** | `runs/wokwi/final/metrics.json` |
| 22 ns | 45.45 MHz | −0.431 ns | model |
| 22.5 ns | 44.44 MHz | **+0.069 ns** | model |
| 23 ns | 43.48 MHz | **+0.569 ns** | model |
| **25 ns** | **40.00 MHz** | **+2.569 ns** | model |

**Every row above 17 ns is a MODEL, not a measurement.** The plan's own constraint
("NEVER claim a gate is closed without the number") forbids treating the model as
a result. The model's *plausibility* rests on the measurement that the path is
clock-bound rather than logic-bound: `docs/TIMING-12-VIOLATIONS.md:11-30` measures
the violating path's **own logic at 3.23 ns against a 17 ns budget** — the
resizer-inserted wire-repair buffers, not the design's gates, are what consume
10.3 ns of it. And `:514-538` measures that the resizer's setup margin is a no-op,
so the gap is in the parasitics, not the logic depth.

### 2.4 The measured slack-vs-period table from `docs/TIMING-12-VIOLATIONS.md`

The measured table the AC requires this document to cite is the wire-length-cap
table at `docs/TIMING-12-VIOLATIONS.md:386-390` — the one that records the
setup-violation count and worst setup slack for each measured configuration:

| the cap | repair buffers | setup violations | worst setup slack | max-slew violations |
|---|---|---|---|---|
| 200 µm | 11,039 in 4,372 nets | 12 | −1.3196 ns | 0 |
| **350 µm** | **4,234 in 2,725 nets** | **37** | **−0.4535 ns** | **0** |
| 4,671 µm | 39 in 44 nets | 149 | −5.8210 ns | 393 |

and the baseline row this unit's period change sits on top of
(`docs/TIMING-12-VIOLATIONS.md:616`):

> **Run 2026-12-28 01:49 UTC (all three corners + 10000 um wire cap): setup 151
> (WNS -5.4311 ns), hold 0** — the hold gate is closed with the corner override
> removed; the setup gate is still open and the 10000 um cap is worse than the 350 um
> cap (37).

**Reading the two tables together.** The wire-cap table shows that setup slack in
this design is dominated by a *routing* variable that has been swept repeatedly
(200 µm → 350 µm → 4,671 µm → 10,000 µm), and the period is a *constraint* variable
that has never been swept at all. The cap sweep produced −1.3196, −0.4535, −5.8210
and −5.4311 ns at a fixed 17 ns; the period sweep is untried. That is the argument
for the period as a lever: it is the one knob that moves the *constraint* rather
than the netlist, so it cannot make congestion worse — it makes the same physical
design legal against a slower clock.

### 2.5 The A/B is clean — measured, not asserted

The plan's sibling unit (`5b00f333`, "Re-run full host GDS flow and measure timing")
is running the 25 ns measurement **in an isolated copy** on the host
(`/home/piotro/.jaisiu/flow-reruns/t25ns`), because `tt_tool.py --harden` calls
`shutil.rmtree("runs/wokwi")` (`tt-support-tools/project.py:532`) and a run in the
shared tree would destroy the 17 ns baseline.

Measured, from the host:

| check | result |
|---|---|
| the two `src/config.json` files differ in exactly **one** key (ignoring `//` comments) | `CLOCK_PERIOD: 17 → 25` |
| synthesis netlist is **byte-identical** | `md5 60081695772c72d26c9863cd6d0cc77e` in both trees |
| the clock tree is **identical** | `runs/wokwi/35-openroad-cts/cts.rpt` `md5 3122d81811a520549be6405efc6d269c` in both trees (1383 buffers, 8842 sinks) |
| step-31 STA `clk period_min` is **identical** | `22.78` in both (this is the *minimum period the design can meet*, and it does not depend on the constraint) |
| the resolved configs differ in exactly **four** keys | `CLOCK_PERIOD` (the variable under test) + `DESIGN_DIR`/`FP_DEF_TEMPLATE`/`VERILOG_FILES` (the same files via the copy's path) |
| every other constraint is identical | `MAX_FANOUT_CONSTRAINT = 10`, `PL_TARGET_DENSITY_PCT = 60`, `RT_MAX_LAYER = Metal4`, `DIE_AREA = [0,0,1724.16,710.64]`, `SYNTH_STRATEGY = AREA 0`, `SYNTH_HIERARCHY_MODE = flatten`, `RUN_POST_GRT_DESIGN_REPAIR = True`, `GRT_DESIGN_REPAIR_MAX_WIRE_LENGTH = 10000`, `STA_CORNERS` = all three |
| the copy is not a hardlink of the shared file | inodes `26216687` vs `21515999`, link count 1 each |

**This is the strongest form of the A/B available: the physical design is provably
identical, so any difference in the setup count is attributable to the constraint
alone.** The netlist and the clock tree are byte-identical; only the SDC's
`create_clock -period` differs.

**The one thing that does change with the period, by design.** The I/O delay budget
scales with the period: `IO_DELAY_CONSTRAINT = 20` (percent of the clock period),
so `set_input_delay` goes from **3.4000 ns** at 17 ns to **5.0000 ns** at 25 ns
(measured in both runs' `resolved.sdc`). This makes the I/O paths *easier*, not
harder. It is a real consequence, and it is the only constraint besides the clock
that moves.

---

## 3. The semantic contract

### 3.1 The invariant that must survive the change

> **The protocol's bit period is a number of clock cycles in the program. The
> silicon's clock period is a constraint. Relaxing the constraint is free for the
> silicon; it is not free for the program.**

Everything in §3.2 is a consequence of that.

### 3.2 The five consequences that must land with the change

These are **not optional**. Each is a measured fact or a hard-coded coupling that
the change breaks.

#### C1 — The CI gate at `.github/workflows/gds.yaml:103` hardcodes 58.8 MHz

The `gds` job's own gate step reads:

```python
if isinstance(fmax, (int, float)) and fmax < 58.8:
    print(f"  FAIL  fmax {fmax} MHz is under the 58.8 MHz constraint")
```

**`fmax` does not move with the clock period.** Measured identity, verified against
all three corners of the baseline `runs/wokwi/final/metrics.json`:

```
fmax(corner) = 1e9 / (P - wns(corner)) / 1e6     [MHz]
```

| corner | `P - wns` | `fmax` from the identity | measured `fmax` |
|---|---|---|---|
| `nom_fast_1p32V_m40C` | 9.1102 ns | 109.7670011 MHz | 109.7670029 MHz |
| `nom_slow_1p08V_125C` | 22.4311 ns | 44.5810121 MHz | 44.5810132 MHz |
| `nom_typ_1p20V_25C` | 13.6743 ns | 73.1298042 MHz | 73.1298057 MHz |

`fmax` is the **reciprocal of the path arrival time**, not of the constraint. The
constraint enters only through the slack. So at 25 ns, with the identical physical
design:

| | 17 ns | 25 ns |
|---|---|---|
| critical-path arrival | 22.4311 ns | 22.4311 ns (**unchanged** — same netlist, same clock tree) |
| worst setup slack | −5.4311 ns | **+2.5689 ns** |
| `fmax` (slow corner) | 44.5810 MHz | **44.5810 MHz (UNCHANGED)** |
| CI gate `fmax < 58.8` | FAIL | **FAIL** |

**So the setup violation count can go to 0 and the CI gate still fails.** The gate
is a second, independent condition, and it is written against the old period. The
change is incomplete without updating it.

*What the gate should become.* The gate's purpose is "the design meets the clock it
asks for". At 25 ns that is `fmax >= 40.0 MHz`. The threshold must be derived from
`CLOCK_PERIOD`, not hardcoded — otherwise the next period change breaks it again.
The measurement stays exactly as it is (read the metric, print the number); only
the constant changes.

#### C2 — The shipped example programs' delay constants are hardcoded for 60 MHz

This is the **cost** of the change, and it is measured from the sources, not
modelled.

`tools/jas.py` has **no clock argument** — its CLI is only `source`, `-o/--output`,
`--listing` (`tools/jas.py:630-632`). The assembler cannot retune a program; the
delay constants are literals in the `.asm` files.

| file | symbol | cycles | intended rate **at 60 MHz** |
|---|---|---|---|
| `programs/uart.asm:27` | `uart_bit_period` | 6250 | 9600 baud |
| `programs/uart.asm:28` | `uart_half_bit` | 3125 | — |
| `programs/uart_tx.asm:48` | `uart_bit_period` | 6250 | 9600 baud |
| `programs/spi.asm:25` | `spi_bit_period` | 60 | 1 MHz |
| `programs/spi.asm:26` | `spi_half_period` | 30 | — |
| `programs/spi_tx.asm:18` | `spi_bit_period` | 60 | 1 MHz |
| `programs/spi_tx.asm:19` | `spi_half_period` | 30 | — |
| `programs/i2c.asm:22` | `i2c_bit_period` | 600 | 100 kHz |
| `programs/i2c_tx.asm:22` | `i2c_bit_period` | 600 | 100 kHz |
| `programs/i2c_tx.asm:23` | `i2c_half_bit` | 300 | — |

Recomputed at 25 ns (40 MHz), the same cycle counts give:

| protocol | rate at 60 MHz | rate at 40 MHz (same cycles) | change |
|---|---|---|---|
| UART 9600 baud | 6250 cycles → 9600 baud | 6250 cycles → **6400 baud** | **−33.3 %** |
| I2C 100 kHz | 600 cycles → 100 kHz | 600 cycles → **66.7 kHz** | **−33.3 %** |
| SPI 1 MHz | 60 cycles → 1 MHz | 60 cycles → **666.7 kHz** | **−33.3 %** |

Every one is exactly 2/3 of its intended rate, because the bit period is a fixed
number of cycles and the cycle is 1.5x longer. Concretely: 6250 cycles is
104.17 µs at 60 MHz (9600 baud) and **156.25 µs** at 40 MHz (**6400 baud**).

**Every shipped example program silently runs at 2/3 of its intended rate** once
the clock is 40 MHz. 100 kHz I2C becomes 66.7 kHz — below the standard's "fast
mode" floor and, for a device that must interoperate, a protocol-compatibility
question, not a rounding question. The `100 kHz` and `400 kHz` I2C settings the
FAQ names as targets would not be met.

*What has to happen to them.* Either (a) the delay constants are re-derived for
40 MHz — 9600 baud becomes 4167 cycles, 100 kHz I2C becomes 400 cycles, 1 MHz SPI
becomes 40 cycles — **and** the `jas.py` docstring's "At 60 MHz that is 1094 us"
becomes "At 40 MHz that is 1638 us", **and** `test/test_jas.py:87-94` and
`tools/check_asm_rtl.py:163` (which both assert `delay 6250` for "9600 baud at
60 MHz") are updated to match; or (b) the programs are left at 60 MHz and the
change is scoped as **silicon-only**, with the board clock left at 60 MHz and the
chip run at 40 MHz by an external divider — which is not what `CLOCK_PERIOD` means
to the flow.

**Option (b) is the one that preserves the programs, and it is coherent**: the
`CLOCK_PERIOD` is the constraint the *STA* uses, and the demo board can drive the
chip's clock pin at 40 MHz. But the silicon's constraint and the board's clock are
then different numbers, and the *program's* cycles are computed against the board's
clock. The two must be stated together, or the numbers are a trap.

**This IR does not choose between (a) and (b).** It specifies that the choice must
be made explicitly, that whichever is chosen must carry its own measured numbers,
and that **the shipped programs' claimed rates must not be left silently wrong**.

#### C3 — `info.yaml`'s `clock_hz: 60000000` is a separate number

`info.yaml:28` declares `clock_hz: 60000000` (60 MHz). It is **not** read by the
flow and **not** read by the precheck (measured: `grep -rn -i clock
tt-support-tools/precheck/*.py` → no hits). It is read by the docs generator
(`tt-support-tools/doc_utils.py:203,279,330`, `project.py:671`) and it is the
number the demo board runs at.

**Leaving it at 60 MHz while the constraint is 40 MHz is defensible** (the board
can drive 60 MHz; the chip is *designed* to meet 40 MHz) — but it is also exactly
the kind of silent mismatch that produced the bug this repo already documents at
`docs/CI-FAILURE-48857041916.md:51`. Whatever is decided, the doc must state which
number is the board clock and which is the design constraint, and that they differ
if they differ.

#### C4 — The FPGA front is on the board clock, not on `CLOCK_PERIOD`

Measured: `grep -rn "CLOCK_PERIOD\|clock_hz" tt-support-tools/tt_fpga.py
tt-support-tools/fpga/` → no hits. The FPGA build is driven by `info.yaml` and the
FPGA's own constraint file (`/home/piotro/.jaisiu/workspace/fpga-jane-street/synth/jane.xdc`).
So the FPGA proof is unaffected by `CLOCK_PERIOD` — **but it is affected if the
programs' delay constants change (C2)**, because the same `.hex` programs run on
both. The FPGA validation is therefore the cheapest way to *prove* C2's fix: load a
retuned program and measure the duty cycle.

#### C5 — `src/config_merged.json` is a stale generated file that still says 17 ns

**This one is not in the plan and it silently defeats the change.** The flow does
**not** read `src/config.json` directly. It reads a *merged* file,
`src/config_merged.json`, which is generated by `tt_tool.py --create-user-config`
(`tt-support-tools/project.py:490-492`) and is what `harden` actually passes to
LibreLane (`tt-support-tools/project.py:541`):

```
harden_cmd = f"python -m librelane ... --run-tag wokwi --force-run-dir runs/wokwi src/config_merged.json"
```

Measured in the shared tree right now:

| file | `CLOCK_PERIOD` |
|---|---|
| `src/config.json` (tracked, the file this unit changes) | `17` |
| `src/config_merged.json` (generated, gitignored) | **`17`** — stale |
| `src/user_config.json` (generated, gitignored) | absent (no `CLOCK_PERIOD` key) |

`src/config_merged.json` and `src/user_config.json` are **gitignored**
(`.gitignore:34-36`), so they are *not* updated by the commit and *not* visible in
`git status`. They are regenerated only when a runner calls
`--create-user-config` first.

**The trap.** Measured across the repo's own runners:

| script | regenerates the merged config? |
|---|---|
| `tools/run_ci_like_runner.sh` | **yes** (`rm -f src/user_config.json src/config_merged.json` then `--create-user-config`) |
| `tools/run_ci_dockerized.sh` | **yes** |
| `tools/run_ci_repro.sh` | **yes** |
| `tools/repro_ci_gds.sh` | **NO** — it only *prints* `src/config_merged.json` and runs it |

Measured with the marker that actually distinguishes them:
`grep -c "rm -f src/user_config.json src/config_merged.json"` → `0` for
`repro_ci_gds.sh`, `1` for each of the other three. (`grep -c create-user-config`
is **not** a valid discriminator here: `repro_ci_gds.sh` mentions it once, but only
in a comment describing what CI does.)

`tools/repro_ci_gds.sh:30-50` reads `src/config_merged.json` and hands it straight
to `python -m librelane … src/config_merged.json`, with no
`--create-user-config` step and no `rm -f src/config_merged.json`. So after this
unit's change lands, **`tools/repro_ci_gds.sh` still runs the design at 17 ns** and
reports a passing setup count that belongs to the *old* constraint. That is a
measurement that lies, which is worse than no measurement.

*What has to happen.* Either (a) `tools/repro_ci_gds.sh` gains the same
`rm -f src/user_config.json src/config_merged.json` + `--create-user-config` step
the other three runners have; or (b) the implementer deletes the stale
`src/config_merged.json` in the same commit that changes `src/config.json`, so
the next run regenerates it. **(b) is the minimum and it is not optional** — a
stale gitignored merged config is exactly the class of bug this repository has
already been bitten by (`docs/CI-FAILURE-48857041916.md`).

Note that the **25 ns measurement is unaffected** — the measurement copy
regenerated its own merged config, and its `src/config_merged.json` reads
`CLOCK_PERIOD = 25` (verified on the host). The trap is only in the shared tree's
`tools/repro_ci_gds.sh` path.

### 3.3 The measurement that closes the gate

| gate | metric | closed when |
|---|---|---|
| setup (slow corner) | `timing__setup_vio__count__corner:nom_slow_1p08V_125C` | **exactly `0`** |
| hold | `timing__hold_vio__count` | `0` (baseline: `0`, measured) |
| CI gate (C1) | `fmax` vs the derived threshold | `fmax >= 1000/CLOCK_PERIOD` |

**Status after this change: `not_run`.** The baseline numbers are the 17 ns
measurements; the 25 ns numbers do not exist yet. The setup gate is **not closed**
by this change and must not be reported as closed by anyone reading this document.

---

## 4. What is NOT claimed

* **The setup gate is not closed.** `not_run` until the host flow re-run writes
  `runs/wokwi/final/metrics.json` for the 25 ns configuration. The model says
  +2.569 ns; the measurement does not exist.
* **The hold gate is not re-measured at 25 ns.** The baseline hold count is `0`
  (measured, 17 ns). Relaxing the period does not tighten hold — the hold check
  is against the *same* clock edge — but the number must still be re-read from the
  25 ns run rather than inherited.
* **`fmax` does not improve.** It is 44.5810 MHz before and after, because it is
  1/arrival and the arrival is unchanged. Any claim that "25 MHz makes fmax
  40 MHz" is wrong; the *constraint* becomes 40 MHz, the *achieved* fmax stays
  44.58 MHz.
* **This does not fix congestion, area, or utilisation.** Utilisation is 98.6 %
  against the die area (1208170 / 1225260) and the die bbox is exactly the 8x4
  boundary (`1724.16 x 710.64 um`, `tt_block_8x4_pgvdd.def`'s `DIEAREA`). Relaxing
  the clock does not move that. The `design__max_slew_violation__count = 380`,
  `design__max_cap_violation__count = 101` and `design__max_fanout_violation__count = 27`
  are unchanged by this change and remain open items.
* **It does not make the CI `gds` job pass.** See C1: the 58.8 MHz constant must be
  updated, or the job fails on a different condition.
* **It does not, by itself, change what the flow measures.** The flow reads the
  *generated* `src/config_merged.json`, not `src/config.json` (C5). Until that file
  is regenerated, a local repro run still measures 17 ns.
* **It does not change the RTL.** No divider, no new state, no `src/*.sv` edit.

---

## 5. Acceptance criteria — how each is checked

| # | criterion | how it is checked | status |
|---|---|---|---|
| 1 | `src/config.json` parses as JSON and `CLOCK_PERIOD` is set to 25.0 ns, with no other `src/` file modified | `python3 -c "import json; c=json.load(open('src/config.json')); print(c['CLOCK_PERIOD'])"` → `25.0`; `git diff --stat src/` shows one file | **IMPLEMENTED** — `src/config.json` carries `"CLOCK_PERIOD": 25.0`, it parses as JSON, and a key-by-key diff against `HEAD` shows exactly one changed value (`CLOCK_PERIOD`: 17 → 25.0) plus the `//` comment. `src/project.sv` and `src/pio.sv` are byte-identical to `HEAD`. |
| 2 | `docs/timing-clock-relaxation.md` cites the FAQ 'no target' clause and the measured slack-vs-period table from `docs/TIMING-12-VIOLATIONS.md` | §2.1 (verbatim FAQ + URL + fetch time) and §2.3/§2.4 (the period table and the wire-cap table, with line citations) | **satisfied by this document** |
| 3 | the doc records the setup gate status as `not_run` (not closed) pending the host flow re-run | §3.3, §4 and the banner in §0 | **satisfied by this document** — the setup gate is `not_run`, and the 25 ns host run was still at step `46-openroad-detailedrouting` when this change was made |

---

## 6. The implementer's checklist (the synthesize unit)

1. `src/config.json`: set `"CLOCK_PERIOD": 25.0`; rewrite the `//` comment to cite
   the FAQ clause, the measured model, and the measured 25 ns result **once it
   exists** (until then: "the 25 ns run is in progress; the gate is `not_run`").
2. **Do not touch** `src/project.sv` or `src/pio.sv`.
3. **Update `.github/workflows/gds.yaml:103-104`** — the `58.8` constant must
   become the 25 ns constraint (40.0 MHz), ideally derived rather than hardcoded
   (C1). Without this, the CI job fails even at zero setup violations.
4. **Decide and apply the program retune (C2)**, or state explicitly that the
   programs stay at 60 MHz and the board clock stays at 60 MHz with the chip
   constrained to 40 MHz — and make `info.yaml`'s `clock_hz` and `src/config.json`'s
   `CLOCK_PERIOD` agree on the record (C3).
5. **Regenerate or delete the stale merged config (C5).** The flow reads
   `src/config_merged.json`, not `src/config.json`, and that file is gitignored and
   still says `17`. Minimum: `rm -f src/config_merged.json` in the same commit.
   Better: give `tools/repro_ci_gds.sh` the `--create-user-config` step the other
   three runners already have, so it can never measure a stale constraint again.
   **Verify** after the change: `python3 -c "import json;print(json.load(open('src/config_merged.json'))['CLOCK_PERIOD'])"`
   must print `25`, or the file must be absent so the flow regenerates it.
6. **Do not edit `runs/wokwi`** — it holds the 17 ns baseline, and
   `tt_tool.py --harden` deletes `runs/wokwi` before it runs
   (`tt-support-tools/project.py:532`). The measurement copy at
   `/home/piotro/.jaisiu/flow-reruns/t25ns` is the correct place to run.
7. **Do not commit from the gateway container.** Commit locally in the shared tree,
   then push from the host:
   `cd /home/piotro/.jaisiu/workspace/tt-jane-street && git push origin master:main`.

---

## 7. How to verify this document's claims

```bash
cd /home/node/.jaisiu/workspace/tt-jane-street

# the baseline numbers this document quotes
python3 -c "
import json; m=json.load(open('runs/wokwi/final/metrics.json'))
for k in ('timing__setup_vio__count__corner:nom_slow_1p08V_125C','timing__hold_vio__count',
          'timing__setup__wns__corner:nom_slow_1p08V_125C','timing__setup__tns__corner:nom_slow_1p08V_125C',
          'timing__clock__fmax__corner:nom_slow_1p08V_125C','design__instance__area','design__die__area'):
    print(k,'=',m[k])
"

# the fmax identity: fmax = 1e9/(P - wns)/1e6
python3 -c "
P=17.0; w=-5.431074410590906
print('implied fmax =', 1e9/(P-w)/1e6, 'MHz   measured = 44.58101315290952')
print('arrival =', P-w, 'ns  -> unchanged by the period')
"

# C1: the hardcoded CI threshold
grep -n "58.8" .github/workflows/gds.yaml

# C2: the hardcoded 60 MHz program constants
grep -n "^\.equ" programs/*.asm

# the RTL has no divider
grep -n "div\|DIV\|prescal" src/pio.sv src/project.sv

# the precheck does not read the clock
grep -rn -i clock tt-support-tools/precheck/*.py

# C5: the stale generated merged config the flow actually reads
python3 -c "import json;print('config_merged CLOCK_PERIOD =', json.load(open('src/config_merged.json'))['CLOCK_PERIOD'])"
# the marker that distinguishes the runners that regenerate it from the one that does not
grep -c "rm -f src/user_config.json src/config_merged.json" tools/repro_ci_gds.sh tools/run_ci_like_runner.sh tools/run_ci_dockerized.sh tools/run_ci_repro.sh

# the two tables this document cites
sed -n '386,390p;616p' docs/TIMING-12-VIOLATIONS.md
```

On the host, the A/B evidence:

```bash
ssh piotro@172.17.0.1
A=/home/piotro/.jaisiu/flow-reruns/t25ns/runs/wokwi
B=/home/piotro/.jaisiu/workspace/tt-jane-street/runs/wokwi
md5sum $A/06-yosys-synthesis/tt_um_jane_street.nl.v $B/06-yosys-synthesis/tt_um_jane_street.nl.v
md5sum $A/35-openroad-cts/cts.rpt                   $B/35-openroad-cts/cts.rpt
grep -n "create_clock" $A/13-openroad-floorplan/resolved.sdc $B/13-openroad-floorplan/resolved.sdc
```

---

## 8. The one-line summary for the operator

**The clock period is genuinely free — the FAQ says so, the RTL has no divider, and
the 25 ns run is a clean single-variable A/B (identical netlist, identical clock
tree).** But the change is **not one line**, and the plan missed three couplings:
the CI gate at `gds.yaml:103` **hardcodes 58.8 MHz** and will still fail at 40 MHz
even with zero setup violations, because `fmax` is 1/arrival and does not move with
the constraint; the **shipped example programs' delay constants are hardcoded
for 60 MHz**, so every one of them silently drops to 2/3 of its intended rate
(100 kHz I2C → 66.7 kHz) unless the constants are retuned; and the flow reads a
**generated, gitignored `src/config_merged.json` that still says 17 ns**, which
`tools/repro_ci_gds.sh` never regenerates — so that repro path would keep measuring
the old constraint and report a misleadingly good number (C5). The setup gate's
status is **`not_run`** — the model predicts +2.569 ns, but the measurement does not
exist yet, and the sibling unit's run is the thing that will produce it.
