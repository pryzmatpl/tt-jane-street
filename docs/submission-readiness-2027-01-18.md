# Submission readiness — Jane Street protocol-emulator ASIC competition

**Deadline:** 11:59pm AoE, **2027-01-18** (that is **2027-01-19 11:59:00 UTC**).
**This document written:** 2026-12-28 14:12 UTC.
**Repository:** `pryzmatpl/tt-jane-street` (public). Remote `origin` = `https://github.com/pryzmatpl/tt-jane-street.git`.
**Chip repo HEAD at time of writing:** `c0fcbae` — "feat(ci): the custom-GDS submission path -- precheck, gate-level test and viewer, off the flow job".
**Local `master` vs `origin/main`:** `origin/main` = `d900a24`, `master` = `c0fcbae`, `git rev-list --left-right --count origin/main...master` = **`0	9`** — **9 commits are unpushed**, including the `custom_gds` workflow, the `submission/` blobs and the clock relaxation. See [§8](#8-the-host-side-push-procedure).

**One-line verdict:** the setup gate — the one gate the plan called open — is **measured closed at the relaxed 25 ns clock: `timing__setup_vio__count__corner:nom_slow_1p08V_125C` = `0`**, against an acceptance of 0, with the RTL byte-identical to the 17 ns baseline. **But the submission is not yet submittable, and the reason is not timing.** The artefact that would be submitted — the GDS committed under `submission/` — is **byte-identical to the 17 ns baseline** (`sha256 968d4d20…`, the same digest as `runs/wokwi/final/gds/tt_um_jane_street.gds`), so it carries the **151-violation** timing, not the 0. The precheck verdict on that artefact is **`not_run`**. Three things must still happen, and they are listed with their numbers in [§9](#9-the-decision-this-document-forces).

---

## 1. The deadline check

| item | value | how it was obtained |
|---|---|---|
| Deadline (verbatim from the FAQ) | "Submit your design by 11:59pm AoE (Anywhere on Earth) on January 18th, 2027." | fetched 2026-12-28 14:07 UTC from <https://blog.janestreet.com/protocol-emulator-asic-competition/#faq> |
| Deadline in UTC | **2027-01-19 11:59:00 UTC** | AoE = UTC−12 |
| Now (this document) | **2026-12-28 14:12 UTC** | container clock |
| **Time remaining** | **21 days, 21 h 47 min** | arithmetic, computed from the two timestamps above |
| "As of 2026-12-27 that is 22 days." | `docs/ENDGAME.md:8` — consistent with the arithmetic above |

**The calendar check is PASS with ~21 days of margin.** The critical path is *not* the calendar; it is the number of full P&R iterations that fit in it. Each full host flow run is ~5.1 h (measured: the 17 ns baseline spanned 307 min across 78 steps) and is the only thing that produces a measured timing number.

---

## 2. The clock-relaxation rationale

### 2.1 The FAQ frees the clock

Verbatim, fetched 2026-12-28 14:07 UTC:

> **What clock frequency should I target?**
> There's no target. Pick one that closes timing after place-and-route and meets the protocols you want to support. The RP2350 on the demo board generates the clock, and Tiny Tapeout has confirmed 60 MHz is OK.

and

> **Which protocols, and how fast?**
> … There are **no fixed speed requirements**, and standard settings (common UART baud rates, SPI modes 0-3, I2C at 100 and 400 kHz) are a good target.

and, on the submission:

> **What sign-off do I need?**
> A clean run through the Tiny Tapeout flow and precheck. You're not expected to run extra sign-off on top of that.

**The 17 ns setting was this repository's own arbitrary choice, not a competition requirement.** `src/config.json` now declares `"CLOCK_PERIOD": 25.0` (**40 MHz**, committed `5bef3ef`); `info.yaml` declares `clock_hz: 60000000` (60 MHz). **Neither is constrained by the FAQ**: `tt-support-tools/project_info.py:211-219` validates `clock_hz` only as "an integer", and the precheck (`grep -rn -i clock tt-support-tools/precheck/*.py`) has no hits on it.

### 2.2 The design has no internal clock divider — the clock is free for the silicon

Measured in the RTL: `src/project.sv` and `src/pio.sv` contain **no divider** — `grep -n -iE 'divider|prescal' src/*.sv` returns one hit, and it is a comment in `src/pio.sv:15`. Every register is clocked directly by `posedge clk` (2 occurrences in each of `src/project.sv` and `src/pio.sv`). Protocol timing is carried entirely by the 16-bit `DELAY` field of each instruction word, **counted in clock cycles**. The bit period is therefore a number in the program and is exact at any clock rate — which is why the clock is a free variable *for the silicon*, and why it is not free *for the software* ([§2.4](#24-⚠-the-cost-the-example-programs-break)).

### 2.3 The measured slack model — and what was measured against it

`docs/TIMING-12-VIOLATIONS.md` gives `slack(P) = -5.4311 + (P - 17)` ns, anchored on the measured 17 ns baseline:

| clock period `P` | frequency | predicted worst setup slack | predicted slow-corner fmax |
|---|---|---|---|
| 17 ns | 58.82 MHz | −5.4311 ns (**measured**) | 44.5810 MHz (**measured**) |
| 22 ns | 45.45 MHz | −0.431 ns | 45.45 MHz |
| 22.5 ns | 44.44 MHz | +0.069 ns | 44.44 MHz |
| 23 ns | 43.48 MHz | +0.569 ns | 43.48 MHz |
| 25 ns | 40.00 MHz | **+2.569 ns** | 40.00 MHz |

**The model predicted +2.569 ns at 25 ns. The measurement returned +0.672 ns.** The measurement is what the record carries; the model's +2.569 ns is a projection and is recorded here only to show that the model **over-predicted the margin by 1.897 ns**. The margin is real (0.672 ns > 0) but it is **3.8× smaller than the model said**. `docs/TIMING-12-VIOLATIONS.md:514-538` measures a > 0.5 ns resizer-vs-signoff STA disagreement, and 0.672 ns is **1.3×** that uncertainty — the margin survives it, but only just.

### 2.4 ⚠ The cost: the example programs break

The delay constants in the shipped programs are **hardcoded for 60 MHz**, and `tools/jas.py` has **no clock argument**, so the host cannot retune them — the numbers are literals in the `.asm` files.

Measured from the program sources:

| file | symbol | cycles | intended rate **at 60 MHz** |
|---|---|---|---|
| `programs/uart.asm` | `uart_bit_period` | 6250 | 9600 baud |
| `programs/uart_tx.asm` | `uart_bit_period` | 6250 | 9600 baud |
| `programs/spi.asm` | `spi_bit_period` | 60 | 1 MHz |
| `programs/spi_tx.asm` | `spi_bit_period` | 60 | 1 MHz |
| `programs/i2c.asm` | `i2c_bit_period` | 600 | 100 kHz |
| `programs/i2c_tx.asm` | `i2c_bit_period` | 600 | 100 kHz |

At 25 ns (40 MHz) the same literals give **exactly 2/3 of the intended rate** — 6250 cycles is 104.17 µs at 60 MHz and **156.25 µs** at 40 MHz:

| protocol | rate at 60 MHz | rate at 40 MHz (same cycles) | change |
|---|---|---|---|
| UART 9600 baud | 9600 baud | **6400 baud** | **−33.3 %** |
| I2C 100 kHz | 100 kHz | **66.7 kHz** | **−33.3 %** |
| SPI 1 MHz | 1 MHz | **666.7 kHz** | **−33.3 %** |

66.7 kHz I2C is **below** the standard's fast-mode floor, and the FAQ names "I2C at 100 and 400 kHz" as a target. **This is a scoring item, and it is not yet fixed.** The six `.equ` lines still carry the 60 MHz constants — `git show 5bef3ef --stat` shows that commit touched only `docs/timing-clock-relaxation.md` and `src/config.json`, and `git log --oneline -3 -- programs/` shows the last change to `programs/` was `6487aeb`, before the relaxation. `docs/timing-clock-relaxation.md:321-340` states the same thing and is the source of the per-clock constant table.

**Two `CLOCK_PERIOD` values must be kept consistent** — and they are **still inconsistent**: `src/config.json` says 25.0 ns (40 MHz) while `info.yaml:28` says `clock_hz: 60000000` (60 MHz). The program constants are computed for 60 MHz. The demo-board clock is 60 MHz (FAQ-confirmed: "Tiny Tapeout measured it at 60 MHz"), so `info.yaml`'s value is the number the *programs* should be built for — but the *silicon* is now constrained to 40 MHz.

### 2.5 The CI gate hardcodes 58.8 MHz — it will fail

`.github/workflows/gds.yaml:103-104`:

```python
if isinstance(fmax, (int, float)) and fmax < 58.8:
    print(f"  FAIL  fmax {fmax} MHz is under the 58.8 MHz constraint")
```

**The measured 25 ns fmax is 41.105 MHz — below 58.8.** So the CI `gds` job's signoff check **would fail a design that meets its own 40 MHz constraint**. The threshold is the 17 ns constraint written as a literal, and it was never derived from `CLOCK_PERIOD`. The `gds` job is the *flow* job — the one the 6-hour wall kills anyway — so this does not block the submission path, but it must not be read as "the design fails". `docs/sram-macro-contingency.md:117-137` records the same finding.

### 2.6 Related documents

| document | what it carries |
|---|---|
| [`docs/timing-clock-relaxation.md`](timing-clock-relaxation.md) | the clock-relaxation unit's own write-up; §0a records the implemented change, §3.2 the five consequences that must land with it |
| [`docs/flow-rerun-25ns.md`](flow-rerun-25ns.md) | the 25 ns re-run record; its `MEASUREMENT-TABLE-25NS` block is still **`not_run`** (see [§3.3](#33-the-25-ns-measurement--and-what-is-still-not_run)) |
| [`docs/custom-gds-submission.md`](custom-gds-submission.md) | the custom-GDS path's specification and measurements; §4.2 measures why `tt05` cannot work here |
| [`docs/sram-macro-contingency.md`](sram-macro-contingency.md) | the SRAM contingency; §0a records the measured 0 and that branch A was taken (contingency not invoked) |

---

## 3. The measured metrics — every gate, with its number

### 3.1 The two competition gates

| gate | acceptance | 17 ns baseline (measured) | **25 ns (measured)** | verdict |
|---|---|---|---|---|
| `timing__setup_vio__count__corner:nom_slow_1p08V_125C` | 0 | **151** | **0** | ✅ **CLOSED at 25 ns** |
| `timing__hold_vio__count` | 0 | **0** | **0** | ✅ **CLOSED** |

The 17 ns baseline is `runs/wokwi/final/metrics.json` (run finished **2026-12-28 01:49 UTC**). The 25 ns value is read from the flow's own metrics dict at the STA step — [§3.3](#33-the-25-ns-measurement--and-what-is-still-not_run) proves the equivalence to `final/metrics.json`.

### 3.2 The 25 ns measurement, gate by gate

Read from `~/.jaisiu/flow-reruns/t25ns/runs/wokwi/57-openroad-stapostpnr/state_out.json`["metrics"] on the host. **STA step directory mtime: 2026-12-28 13:02:02 UTC**; the run started **2026-12-28 09:55 UTC**; the flow's own `resolved.json` confirms `"CLOCK_PERIOD": 25`.

| metric | 17 ns baseline | **25 ns measured** | verdict |
|---|---|---|---|
| `timing__setup_vio__count__corner:nom_slow_1p08V_125C` | 151 | **0** | ✅ closed |
| `timing__setup_vio__count__corner:nom_typ_1p20V_25C` | 0 | **0** | closed |
| `timing__setup_vio__count__corner:nom_fast_1p32V_m40C` | 0 | **0** | closed |
| `timing__setup__ws__corner:nom_slow_1p08V_125C` | −5.431074410590906 ns | **+0.6721752233963078 ns** | closed |
| `timing__setup__wns__corner:nom_slow_1p08V_125C` | −5.431074410590906 | **0.0** | closed |
| `timing__setup__tns__corner:nom_slow_1p08V_125C` | −191.0757615103208 | **0.0** | closed |
| `timing__hold_vio__count__corner:nom_slow_1p08V_125C` | 0 | **0** | closed (re-measured, not inherited) |
| `timing__hold__ws__corner:nom_slow_1p08V_125C` | 0.6801557287676224 | **0.6966644125437886** | closed |
| `timing__clock__fmax__corner:nom_slow_1p08V_125C__clock:clk` | 44.58101315290952 MHz | **41.10519824151312 MHz** | meets the 40 MHz constraint — see [§2.5](#25-the-ci-gate-hardcodes-588-mhz--it-will-fail) |
| `timing__clock__fmax__corner:nom_typ_1p20V_25C__clock:clk` | 73.12980569791743 | **66.00012959935322** | — |
| `timing__clock__fmax__corner:nom_fast_1p32V_m40C__clock:clk` | 109.76700290358792 | **102.60560356984635** | — |
| `route__drc_errors` | 0 | **0** | closed |
| `design__power_grid_violation__count` | 0 | **0** | closed (VPWR 0, VGND 0) |
| `antenna__violating__nets` | 1 | **0** | improved |
| `design__disconnected_pin__count` | 1 | **1** | not grown (`__critical_disconnected_pin__count` = 0) |
| `design__instance__count` | 87,385 | **87,365** | −20 |
| `design__instance__area` | 1,208,170 µm² | **1,208,170 µm²** | unchanged |
| `design__die__area` | 1,225,260 µm² | **1,225,260 µm²** | unchanged |
| `design__instance__utilization` | 0.804938 | **0.804884** | (stdcell-over-instance; see below) |
| `design__die__bbox` | `0.0 0.0 1724.16 710.64` | **`0.0 0.0 1724.16 710.64`** | unchanged — the 8×4 boundary exactly |
| `design__max_slew_violation__count` | 380 | **457** | ⚠ worse (+77) |
| `design__max_cap_violation__count` | 101 | **96** | better |
| `design__max_fanout_violation__count` | 27 | **29** | ⚠ worse (+2) |
| `design__lint_error__count` / `__lint_warning__count` | 0 / 16 | **0 / 16** | clean |
| `design__inferred_latch__count` | 0 | **0** | clean |
| `synthesis__check_error__count` | 0 | **0** | clean |
| `flow__errors__count` / `flow__warnings__count` | 0 / 0 | **0 / 0** | clean |
| `design__instance__count__macros` / `__area__macros` | 0 / 0 | **0 / 0** | no SRAM instantiated |
| `timing__unannotated_net__count` | 176 | **176** | unchanged |
| `clock__skew__worst_setup__corner:nom_slow_1p08V_125C` | 0.47250138472570663 ns | **0.510113965506924 ns** | — |
| `clock__skew__worst_hold__corner:nom_slow_1p08V_125C` | −0.6921990954124584 ns | **−0.6988253507000345 ns** | — |

**Three numbers are read as they are, not smoothed over.**

* **`max_slew` 380 → 457 and `max_fanout` 27 → 29.** These are *transition* and *fanout* design-rule checks, not timing: they are computed from the placed netlist's wire lengths and drive strengths, and a longer clock period lets the resizer keep more pre-CTS buffering. They were already failing at the baseline and they are **not** part of this document's acceptance criteria — but they must be read, not ignored.
* **`fmax` 44.581 → 41.105 MHz.** `fmax` is `1/arrival` — the period the design *could* run at, not the period it was *constrained* to. Relaxing the constraint does not improve the arrival time. The achieved fmax is 41.1 MHz against a **40 MHz** constraint, i.e. **the design meets its own constraint, with 0.672 ns of setup slack.**

**Five metrics are `not_run` at 25 ns** and are reported as such, not as zero: `ir__drop__worst`, `klayout__drc_error__count`, `magic__drc_error__count`, `design__lvs_error__count`, `design__xor_difference__count` — all **absent** from the STA step's metrics dict (the flow's own key set there has **263** keys). Those are produced by steps **after** the STA step (LVS at 64, KLayout DRC at 67, IR at 71), and the run had not reached them when this document was written (last step directory present: `66-magic-drc`). **They are `not_run` at 25 ns.** The 17 ns baseline values for them (0 / 0 / 0 / 0 / 0, `ir__drop__worst` = 0.000509) are recorded in [§3.4](#34-the-17-ns-baseline-in-full--for-the-metrics-the-25-ns-run-has-not-reached-yet) and are **not** claimed to carry over.

### 3.3 The 25 ns measurement — and what is still `not_run`

**The setup gate is measured closed at 25 ns.** The number is `0`, read from the artefact the final metrics file is built from. The equivalence is **proven, not assumed** — the same construction as the baseline's:

1. **The metric is produced at step 57, the STA step.** In the 17 ns baseline, `runs/wokwi/57-openroad-stapostpnr/state_out.json` carries `timing__setup_vio__count__corner:nom_slow_1p08V_125C` = **151** — the same value `final/metrics.json` reports. **Verified.**
2. **It is carried unchanged to the end.** Reading that key in the baseline at step 78 (`78-misc-reportmanufacturability/state_in.json`) gives **151**, and `final/metrics.json` and that step's metrics dict have **identical key sets and zero differing values** — **verified programmatically.**
3. **The human-readable report agrees.** The baseline's `57-openroad-stapostpnr/summary.rpt` prints *Setup Vios* = **151** for the slow corner; the 25 ns run's prints **0**, and its slow-corner row reads `0.6967 | 0.6967 | 0.0000 | 0 | 0 | 0.6722 | 0.6722 | 0.0000 | 0 | 0 | 93 | 457` — setup violations **0**, hold violations **0**, worst setup slack **0.6722**.

**What is still `not_run` for the 25 ns run:** `final/metrics.json` itself (the run was at step 66 of 78 at 14:12 UTC; `final/` does not exist), and therefore `docs/flow-rerun-25ns.md`'s `MEASUREMENT-TABLE-25NS` block, which still reads `not_run` in every row. The `tools/fill_25ns_table.py` committer refuses to write a value that was not measured, so the table will be filled from the run's own output when the run lands — **not by hand**. Until then, the 25 ns numbers in this document are cited against the STA step's own file, with its mtime, and are labelled as such.

### 3.4 The 17 ns baseline in full — for the metrics the 25 ns run has not reached yet

`runs/wokwi/final/metrics.json`, mtime **2026-12-28 01:48:58 UTC**, run finished **2026-12-28 01:49 UTC**.

| metric | measured | note |
|---|---|---|
| `timing__setup_vio__count__corner:nom_slow_1p08V_125C` | **151** | the gate the relaxation closed |
| `timing__hold_vio__count` | **0** | closed |
| `timing__setup__ws__corner:nom_slow_1p08V_125C` | **−5.431074410590906 ns** | |
| `timing__setup__tns__corner:nom_slow_1p08V_125C` | **−191.0757615103208 ns** | |
| `timing__clock__fmax__corner:nom_slow_1p08V_125C__clock:clk` | **44.58101315290952 MHz** | |
| `route__drc_errors` | **0** | signoff DRC clean |
| `magic__drc_error__count` / `klayout__drc_error__count` | **0 / 0** | |
| `design__lvs_error__count` | **0** | |
| `design__xor_difference__count` | **0** | |
| `design__power_grid_violation__count` | **0** | VPWR 0, VGND 0 |
| `ir__drop__worst` | **0.000509** | |
| `design__disconnected_pin__count` | **1** | `__critical_disconnected_pin__count` = 0 |
| `antenna__violating__nets` | **1** | `antenna__violating__pins` = 1; `antenna_diodes_count` = 59 |
| `design__instance__count` | **87,385** | 49,954 stdcell + 16,767 timing_repair_buffer + 1,557 clock_buffer + 37,431 fill_cell + … |
| `design__instance__area` | **1,208,170 µm²** | stdcell 972,504 + fill 235,669 + timing-repair 203,543 + clock 36,747 + … |
| `design__die__area` | **1,225,260 µm²** | 1.225 mm² |
| `design__instance__utilization` | **0.804938 (80.49 %)** | ⚠ *not* 98.6 % — see below |
| `design__die__bbox` | **`0.0 0.0 1724.16 710.64`** | µm — **exactly** the 8×4 boundary |
| `design__core__bbox` | `2.88 3.78 1721.28 706.86` | µm |
| `design__nets` / `design__io` / `design__rows` | 49,645 / 45 / 186 | |
| `design__max_slew_violation__count` | **380** | |
| `design__max_cap_violation__count` | **101** | |
| `design__max_fanout_violation__count` | **27** | |
| `design__lint_error__count` / `__lint_warning__count` | **0 / 16** | |
| `design__inferred_latch__count` | **0** | |
| `synthesis__check_error__count` / `design__instance_unmapped__count` | **0 / 0** | |
| `flow__errors__count` / `flow__warnings__count` | **0 / 0** | |
| `power__total` | 0.04927270486950874 W | internal 0.03658675402402878, switching 0.012661410495638847, leakage 2.4538352590752766e−05 |
| `timing__unannotated_net__count` | **176** | `__filtered__count` = 0 |

**Two corrections to the plan's baseline text, carried forward.** "UTILISATION 98.6 %" is *core area over die area* (1,208,170 / 1,225,260 = 0.986052); the metrics file's `design__instance__utilization` = 0.804938 is *stdcell area over total instance area* (972,504 / 1,208,170 = 0.804940). **Both are quoted verbatim; they measure different things.** For the cross-die-mux root cause in `docs/TIMING-12-VIOLATIONS.md`, **98.6 %** is the relevant one.

**The die bbox is exactly the 8×4 boundary.** `tt-support-tools/tech/ihp-sg13cmos5l/def/tt_block_8x4_pgvdd.def:6` reads `DIEAREA ( 0 0 ) ( 1724160 710640 ) ;` — 1,724.16 × 710.64 µm. ✔ The design fills its full allocation.

### 3.5 The prior run, for comparison

`runs/wokwi-prev/final/metrics.json` (mtime **2026-12-26 21:37:58 UTC**):

| metric | `wokwi-prev` (2026-12-26 21:38) | `wokwi` (2026-12-28 01:49) |
|---|---|---|
| setup violations (slow) | 12 | **151** |
| setup worst slack | −1.319588031751047 ns | −5.431074410590906 ns |
| setup TNS | −13.553599515232206 ns | −191.0757615103208 ns |
| **hold violations** | **8,674** | **0** |
| hold worst slack | **−0.17660662321327641 ns** | 0.09743162108442369 ns |
| fmax (slow) | 54.586381554456985 MHz | 44.58101315290952 MHz |
| `route__drc_errors` | 0 | 0 |
| max-slew violations | **0** | 380 |
| max-cap violations | **0** | 101 |
| max-fanout violations | 16 | 27 |
| `ir__drop__worst` | 0.000313 | 0.000509 |
| `antenna__violating__nets` | **0** | 1 |
| instance count | 97,274 | 87,385 |
| utilisation | 0.749139 | 0.804938 |

**`wokwi-prev` was NOT a clean run.** It carried **8,674 hold violations** (8,667 at the fast corner, 7 at typ), worst hold slack −0.17660662321327641 ns. That matches `docs/ENDGAME.md:55`. The hold gate was closed afterwards by **removing the single-corner resizer override** (commit `5fc1957`). **The 10000 µm wire cap made setup worse, not better** — 12 → 151 violations.

**The 350 µm wire cap run has no `metrics.json` in the tree** — `runs/wokwi-350-override/` contains only steps 01–06 plus logs, with **no `final/` directory**. Its 37-violation / −0.4535 ns figures are *reported, not independently verifiable here*.

---

## 4. The competition's own bar, and where this repository stands

All rows measured from the repo, the GitHub Actions API and the FAQ (fetched 2026-12-28 14:07 UTC).

| FAQ requirement | verbatim | status |
|---|---|---|
| "a link to your public repository with their RTL, tests and a passing GDS/precheck from the Tiny Tapeout flow" | the submission bar | ⚠ see [§5](#5-the-precheck--the-actual-submission-bar) |
| "Please also include documentation of your architecture and instruction set, your assembler or toolchain with example programs, and a write-up of your verification approach." | | ✅ `docs/ARCHITECTURE.md`, `docs/info.md`, `tools/jas.py`, `programs/*.asm`, `docs/VERIFICATION.md` |
| "A clean run through the Tiny Tapeout flow and precheck." | the sign-off | ⚠ the flow run is clean at 25 ns; **the precheck on the submitted artefact is `not_run`** |
| "We strongly recommend gate-level simulation to catch design (and occasionally tool) errors." | | ⚠ the `gl_test` job exists; it has **never run** ([§6.2](#62-the-ci-state--measured-from-the-actions-api)) |
| "Set the tile size in info.yaml to 8x4." | | ✅ die bbox is exactly the 8×4 boundary |
| "Can I use SRAM macros? … There's no limit on the number of macros beyond area." | | ✅ permitted; `design__instance__count__macros` = 0 (none instantiated) |
| "no fixed speed requirements … common UART baud rates, SPI modes 0-3, I2C at 100 and 400 kHz … are a good target" | | ❌ the shipped programs now run at **2/3** of those rates ([§2.4](#24-⚠-the-cost-the-example-programs-break)) |
| "Can you use AI tools? … Please describe how you used them in your write-up." | | ⬜ **not yet written** — this document and the sibling write-ups are the raw material; the FAQ asks for it explicitly |

### 4.1 The 24-pin budget

The FAQ says "24 digital pins: 8 inputs, 8 outputs and 8 bidirectional, plus clock and reset." The design's `design__io` = **45**, which is the pad-cell count (45 = 24 + clock + reset + spares), not the pin count. The precheck's `pin_check` is the authority on the pin budget; it is part of the `not_run` precheck.

---

## 5. The precheck — the actual submission bar

**"a link to your public repository with their RTL, tests and a passing GDS and precheck"** — the precheck is the competition's bar, and **it has never run on this repository.**

### 5.1 What is measured

| fact | value | how |
|---|---|---|
| the precheck's own PASS transcript | `PRECHECK_RC=0`, "Precheck passed for /work/work/gds/tt_um_jane_street.gds! 🎉" | `docs/PRECHECK-BLOCKERS.md` (measured 2026-12-26) |
| the GDS that PASS ran on | `runs/wokwi-prev/final/gds/tt_um_jane_street.gds` (`sha256 033a270b6218b12b863b552101e064e49b56a9671b0ae9e34711b088a0d78491`) | named explicitly by the function-level checks in `docs/PRECHECK-BLOCKERS.md` |
| the released GDS (the submission of record) | `sha256 776e4e4db60714d77a5fa11b23c18b386039b3399cfc4956e317d7f2e0998091` | `../release/tt_um_jane_street/gds/tt_um_jane_street.gds` |
| TopMetal1 shapes, released GDS | **767** → the forbidden-layer check **fails** on it | `tools/gdsread.py` |
| TopMetal1 shapes, `wokwi-prev` GDS | **0** → the check **passes** | `tools/gdsread.py` |
| TopMetal1 shapes, the GDS committed under `submission/` | **0** — no layer 125 or 126 in its declared (layer, datatype) set | `tools/gdsread.py` on the decompressed blob |
| the LEF the precheck parses | **270 / 270** RECT lines parseable, `ORIGIN` present, 0 `VIARULE` | `docs/PRECHECK-BLOCKERS.md` |
| the released LEF | **zero** parseable RECT lines | same |

### 5.2 The three things that are `not_run`

1. **The precheck on the GDS this repository would submit** — `submission/tt_um_jane_street.gds.gz` decompresses to `sha256 968d4d20b015b44f810b546eb9c9a6df264ae2458d6cb6bfabe853286ccac217`, which is **byte-identical to `runs/wokwi/final/gds/tt_um_jane_street.gds`** — the **17 ns** baseline. Its `submission/metrics.json` carries `timing__setup_vio__count__corner:nom_slow_1p08V_125C` = **151** (verified: the file is key-for-key identical to `runs/wokwi/final/metrics.json`). **The precheck has never run on it. → `not_run`.**
2. **The precheck on the 25 ns GDS** — the 25 ns run had not produced `final/gds/` at 14:12 UTC (`NO_FINAL_GDS`). **→ `not_run`.**
3. **The CI `precheck` job** — skipped in every measured `gds` run, because `precheck`/`gl_test`/`viewer` all had `needs: gds` and the `gds` job was killed at the 6-hour wall. **→ `not_run`** until the `custom_gds` workflow is pushed and run.

**A `not_run` is a valid result and is reported as `not_run`.** The measured PASS in `docs/PRECHECK-BLOCKERS.md` is real, but it is a PASS on the `wokwi-prev` artefacts, whose **LEF is a different file** from the current one (`cmp` → DIFFERENT; digests `ea8c405d…` vs `2c7febb3…`), and which carry the **12-violation** timing, not 151 and not 0.

---

## 6. The `custom_gds` submission path

### 6.1 The FAQ authorises it

> **Can I use my own GDS flow?**
> Please stick to the Tiny Tapeout flow, since that's how the winning designs get onto the shuttle. If your design is big enough to hit GitHub Actions' 6-hour limit, you can run the flow locally and submit using Tiny Tapeout's custom GDS action instead. Use the latest `ttihp27a` release of the action. It still needs to pass precheck. The analog template shows how it's set up.

### 6.2 The CI state — measured from the Actions API

Fetched 2026-12-28 14:03–14:15 UTC from the GitHub Actions API for `pryzmatpl/tt-jane-street`.

**The last 100 runs, by workflow and conclusion:**

| workflow | conclusion | count |
|---|---|---|
| `gds` | completed / **cancelled** | **20** |
| `gds` | completed / **failure** | **12** |
| `gds` | **in_progress** | **1** |
| `docs` | completed / success | 34 |
| `test` | completed / success | 31 |
| `test` | completed / failure | 2 |

**The skip cascade, at job level**, from run `52170570753` (the measured 6-hour cancellation):

| job | status | conclusion | started | completed |
|---|---|---|---|---|
| `gds` | completed | **cancelled** | 2026-12-27T20:59:08Z | 2026-12-28T02:59:25Z |
| `viewer` | completed | **skipped** | 2026-12-28T02:59:26Z | 2026-12-28T02:59:25Z |
| `gl_test` | completed | **skipped** | 2026-12-28T02:59:26Z | 2026-12-28T02:59:26Z |
| `precheck` | completed | **skipped** | 2026-12-28T02:59:26Z | 2026-12-28T02:59:26Z |

The `gds` job ran **6 h 0 min 17 s** and was cancelled at the wall, publishing **no artifact**; the three dependent jobs were skipped **0 s later**. **The precheck has therefore never run on this repository.** The currently-running `gds` run `52264106328` (started 2026-12-28T09:15:33Z) has **1 job** — the `gds` job alone — because at HEAD `d900a24` the dependents still said `needs: gds`.

**The `custom_gds` workflow is in the tree but has never run**, because it is 9 commits ahead of `origin/main` and unpushed. `GET /repos/pryzmatpl/tt-jane-street/actions/workflows` returns **4 workflows** — `docs`, `fpga`, `gds`, `test` — and **no `custom_gds`**. **→ `not_run`.**

### 6.3 The workflow that is wired

`.github/workflows/custom_gds.yaml` (committed `c0fcbae`), with four jobs:

| job | `needs` | action | what it does |
|---|---|---|---|
| `custom_gds` | — | `TinyTapeout/tt-gds-action/custom_gds@715292c32fb10dbb8efe8e4378e66828e6977c05` | decompresses the committed GDS/LEF/netlist, **verifies the digests**, reads `top_module` from `info.yaml`, publishes the `tt_submission` artefact |
| `precheck` | `custom_gds` | `TinyTapeout/tt-gds-action/precheck@715292c…` | **the submission gate** |
| `gl_test` | `custom_gds` | *(the action's own steps, run inline)* | installs the PDK, runs the gate-level tests, checks `results.xml` with the repo's own `test/check_results.py` |
| `viewer` | `custom_gds` | `TinyTapeout/tt-gds-action/viewer@715292c…` | the 3D viewer / Pages deploy |

**The `needs:` edge is the whole fix.** The official template's `precheck`/`viewer` jobs say `needs: gds`, where `gds` is the *job that runs custom_gds* — a job that finishes in minutes, not one that is killed at the 6-hour wall. Here the flow job already owns the name `gds`, so the producer is named `custom_gds` and the three dependents say `needs: custom_gds`. **The `gds` job is left alone**: it is the evidence-producing run, it still reports `cancelled` honestly, and `tools/check_tools_ref.py` reads its `tools-repo`/`tools-ref` out of it.

**The pin is `715292c32fb10dbb8efe8e4378e66828e6977c05`, a commit SHA — not `tt05`.** This is a **measured correction to the plan's own instruction**, and `docs/custom-gds-submission.md:238-270` carries the measurement:

| property | `custom_gds@tt05` | `custom_gds@715292c…` |
|---|---|---|
| artifact published | **`GDS`** | **`tt_submission`** — which is what `precheck@715292c` downloads (`precheck/action.yml:29-32`) |
| `pdk.json` | **not written** | written (`{"PDK": …}`) |
| `precheck/` directory | **absent** (404) | present |
| the repository's own guard `tools/check_pinned_actions.py` | **exit 1** — "not a commit SHA" | **exit 0** |

The `tt05` tag is also from **2023-11-01** (`8bcb16c23355a6cd4fb569104253341e3727a67f`), three years before this repository. And the FAQ's "use the latest `ttihp27a` release" is satisfied by the SHA: `custom_gds/action.yml`, `precheck/action.yml`, `gl_test/action.yml` and `viewer/action.yml` are **byte-identical** between tag `ttihp27a` and `715292c…` (measured with `diff`). So the SHA satisfies the FAQ's *intent* and the repository's SHA discipline at the same time.

**Both repository guards pass on the wired tree** (measured 2026-12-28 14:11 UTC):

```
$ python3 tools/check_pinned_actions.py
checked 24 action uses across .github/workflows
PASS  every workflow uses the same tt-support-tools commit
PASS  every third-party action is pinned to a commit SHA        # rc=0

$ python3 tools/check_tools_ref.py
  ref  = 18d837117bb87eb958fb0bd8702b498aed1652f7
PASS  the design routes on Metal4, and TopMetal1 is left to the power grid   # rc=0
```

### 6.4 ⚠ The artefact that would be submitted is the **17 ns** GDS

This is the single most consequential fact in this document.

| artefact | source | digest | carries |
|---|---|---|---|
| `submission/tt_um_jane_street.gds.gz` (8,367,140 B) → `submission/gds/tt_um_jane_street.gds` | `runs/wokwi/final/gds/tt_um_jane_street.gds` | **`968d4d20b015b44f810b546eb9c9a6df264ae2458d6cb6bfabe853286ccac217`** | **the 17 ns design: setup_vio = 151** |
| `submission/tt_um_jane_street.lef` | `runs/wokwi/final/lef/tt_um_jane_street.lef` | `2c7febb33697ab7c89980e6a41fbe4762606a04113cdfee872e4e51bc9a9e278` | 17 ns |
| `submission/tt_um_jane_street.nl.v.gz` → `submission/netlist/tt_um_jane_street.nl.v` | `runs/wokwi/final/nl/tt_um_jane_street.nl.v` | `537365f7f418d32e5c55b8ef1dfbab014ae4897c50e1941d86de1ab733c51800` | 17 ns |
| `submission/metrics.json` | `runs/wokwi/final/metrics.json` | `dbe834d94f30d7b2897f4c350ffe50e0452c441fcd047895c23e63aa099ae378` | 17 ns: setup_vio = **151** |

**Verified by digest**, not by inspection: the decompressed `submission/gds/tt_um_jane_street.gds` hashes to `968d4d20…`, which is **exactly** the digest of `runs/wokwi/final/gds/tt_um_jane_street.gds`; and `submission/metrics.json` is **key-for-key identical** to `runs/wokwi/final/metrics.json` (`timing__setup_vio__count__corner:nom_slow_1p08V_125C` = 151 in both).

**So the submission path is wired and correct, and it is currently pointing at the timing-failing artefact.** Shipping it would submit a GDS that fails the signoff the relaxation was meant to fix. And the CI `gds` job's own gate would read the 17 ns `fmax` of 44.58 MHz against its 58.8 MHz floor — **44.58 < 58.8, so that gate fails too.**

**The fix is mechanical**: when the 25 ns run lands, replace the four files under `submission/` with the 25 ns run's `final/` artefacts, regenerate `SHA256SUMS` and `DIGESTS.sha256`, and re-commit. **Until that happens, the repository's `submission/` directory carries the 17 ns design.**

### 6.5 `custom_gds` does not write a `metrics.json`

`docs/custom-gds-submission.md:236` records it: the action copies the GDS/LEF/netlist into `tt_submission/` and writes `pdk.json` and `commit_id.json`, but **no `metrics.json`**. The measured timing evidence therefore has to live in `docs/` — which is why this document exists. The repository's own `submission/metrics.json` is a **separate, committed** copy, not something the action produces.

---

## 7. What is `not_run` — the complete list

Every one of these is reported as `not_run`. **No unmeasured zero is claimed anywhere in this document.**

| result | status | why |
|---|---|---|
| `final/metrics.json` for the 25 ns run | **not_run** | the run was at step 66 of 78 at 14:12 UTC |
| `final/gds/` for the 25 ns run | **not_run** | `NO_FINAL_GDS` |
| `ir__drop__worst`, `klayout__drc_error__count`, `magic__drc_error__count`, `design__lvs_error__count`, `design__xor_difference__count` at 25 ns | **not_run** | absent from the STA step's 263-key metrics dict; produced after step 57 |
| the precheck on the committed `submission/` GDS | **not_run** | never run on that file |
| the precheck on the 25 ns GDS | **not_run** | the GDS does not exist yet |
| the CI `precheck` job | **not_run** | skipped in every measured `gds` run; the `custom_gds` workflow is unpushed |
| the CI `gl_test` job | **not_run** | same skip cascade; the `custom_gds` workflow is unpushed |
| the CI `viewer` job | **not_run** | same skip cascade |
| the `custom_gds` workflow itself | **not_run** | 9 commits ahead of `origin/main`; the Actions API lists no `custom_gds` workflow |
| the 30 ns contingency run | **not_run** | **not required** — the measured 25 ns count is 0, so the branch condition is false; `docs/flow-rerun-30ns.md` records it as a contingency with a blank table |
| the FPGA bitstream | **not_run** | not part of the submission bar |
| formal verification | **not_run** | not required by the FAQ |
| SRAM instantiation | **not_run / not invoked** | `design__instance__count__macros` = 0; branch A was taken (`docs/sram-macro-contingency.md` §0a) |

### 7.1 Measured but not verifiable in this tree

| result | status | note |
|---|---|---|
| the 350 µm wire-cap run: 37 violations, worst −0.4535 ns | **reported, not verifiable here** | `runs/wokwi-350-override/` has steps 01–06 and **no `final/`** |
| the precheck PASS on the `wokwi-prev` artefacts | **measured 2026-12-26**, on a *different* LEF and the *12-violation* timing | [§5.1](#51-what-is-measured) |

---

## 8. The host-side push procedure

**The container this document was written in holds no GitHub credentials.** Push from the host, where the credentials are.

### 8.1 Commit locally, in the shared tree

The chip repository is a **bind mount**: the same tree is `/home/node/.jaisiu/workspace/tt-jane-street` here and `/home/piotro/.jaisiu/workspace/tt-jane-street` on the host. Commit **in the shared tree** — the host sees the same commit.

```bash
# IN THE SHARED TREE (either side sees it)
cd /home/node/.jaisiu/workspace/tt-jane-street     # on the host: /home/piotro/.jaisiu/workspace/tt-jane-street
git status --short
git add docs/submission-readiness-2027-01-18.md   # explicit paths only -- never `git add -A`
git commit -m "docs(submission): the readiness record -- the setup gate is measured closed at 25 ns, and the shipped GDS is still the 17 ns one"
git show --stat --oneline HEAD                    # verify only the intended file is listed
```

### 8.2 Push from the host

```bash
# ON THE HOST
ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
    -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/home/node/.ssh/known_hosts \
    -o BatchMode=yes piotro@172.17.0.1

cd /home/piotro/.jaisiu/workspace/tt-jane-street
git push origin master:main
```

**Verify the push landed:**

```bash
git rev-list --left-right --count origin/main...master   # was 0	9 before the push; must be 0	0
git log --oneline -1 origin/main
```

### 8.3 ⚠ Pushing triggers the CI, and the `gds` job will fail

`origin/main` is `d900a24` and `master` is `c0fcbae` — **9 commits unpushed**, including the `custom_gds` workflow, the `submission/` blobs and the clock relaxation. Pushing them starts a `gds` run that **will** be cancelled at the 6-hour wall (measured: 20 of the last 33 `gds` runs were cancelled), and it will now read **`CLOCK_PERIOD` = 25** and the **`fmax` 58.8 MHz** floor — against a measured fmax of **41.105 MHz** ([§2.5](#25-the-ci-gate-hardcodes-588-mhz--it-will-fail)). **That failure is expected and is not a design failure**; the `custom_gds` workflow is the submission path, and it runs in minutes.

**Order of operations that matters:** the `submission/` blobs must be replaced with the **25 ns** artefacts *before* the push, or the push publishes the 17 ns GDS ([§6.4](#64-⚠-the-artefact-that-would-be-submitted-is-the-17-ns-gds)).

### 8.4 Run the flow on the host

The GDS flow cannot be run from this container — the gateway blocks EDA commands. Run it on the host, in the host runner image:

```bash
# ON THE HOST, from the repo root
cd /home/piotro/.jaisiu/workspace/tt-jane-street
tools/run_flow_on_host.sh
```

---

## 9. The decision this document forces

The setup gate is closed. The remaining work is **not** timing — it is **shipping the right artefact**, and it is three items, in this order.

| # | what must happen | why | gate value today |
|---|---|---|---|
| **1** | **Replace `submission/` with the 25 ns artefacts** — GDS, LEF, nl netlist, metrics.json — and regenerate `SHA256SUMS` + `DIGESTS.sha256` | the committed GDS is byte-identical to the 17 ns baseline and carries setup_vio = **151** | `not_run` — the 25 ns `final/` does not exist yet |
| **2** | **Re-derive the six `programs/*.asm` `.equ` constants for the shipped clock**, and make `info.yaml`'s `clock_hz` agree with `src/config.json` | at 25 ns every shipped program runs at **2/3** of the FAQ's named target rates — I2C at 66.7 kHz, below the fast-mode floor | ❌ not done — the literals are still the 60 MHz ones |
| **3** | **Push from the host** and let `custom_gds` → `precheck` → `gl_test` → `viewer` run | the precheck is the competition's bar and has **never run** | `not_run` — 9 commits unpushed |

**Two things that are *not* on this list**, and why:

* **The 30 ns contingency is not required.** Its branch condition — "the measured setup violation count after the relaxed-clock host run is still above 0" — is **false**: the measured count is **0**. `docs/flow-rerun-30ns.md` records it as a contingency with a blank table and it stays that way.
* **The SRAM contingency is not invoked.** Same branch condition, same answer. `docs/sram-macro-contingency.md` §0a records the measurement and that branch A was taken; `design__instance__count__macros` = **0**, and **no RTL was changed**. The freed area is instead the documented route to a deeper instruction memory — `docs/ENDGAME.md:49` records that `i2c_tx.asm` (101 words) and `spi_tx.asm` (80 words) **do not fit** the current 64-word memory. That is a feature, not a gate.

### 9.1 The gate summary — one line each

| gate | acceptance | measured | verdict |
|---|---|---|---|
| `timing__setup_vio__count__corner:nom_slow_1p08V_125C` @ 25 ns | 0 | **0** | ✅ **CLOSED** — measured at the STA step, 2026-12-28 13:02:02 UTC |
| `timing__hold_vio__count` @ 25 ns | 0 | **0** | ✅ **CLOSED** — re-measured, not inherited |
| `route__drc_errors` @ 25 ns | 0 | **0** | ✅ closed — measured at step 57 |
| `design__power_grid_violation__count` @ 25 ns | 0 | **0** | ✅ closed — VPWR 0, VGND 0 |
| `antenna__violating__nets` @ 25 ns | 0 | **0** | ✅ closed (improved from 1) |
| `design__disconnected_pin__count` @ 25 ns | — | **1** | ⬜ not grown; `__critical_disconnected_pin__count` = 0 |
| `design__max_slew_violation__count` @ 25 ns | — | **457** | ⚠ worse than the baseline's 380 — read, not ignored |
| `design__max_fanout_violation__count` @ 25 ns | — | **29** | ⚠ worse than the baseline's 27 |
| `ir__drop__worst` @ 25 ns | — | **not_run** | step 71, not reached |
| `klayout__drc_error__count` / `magic__drc_error__count` @ 25 ns | 0 | **not_run** | steps 67 / 66, not finished |
| `design__lvs_error__count` @ 25 ns | 0 | **not_run** | step 64, not finished |
| `design__xor_difference__count` @ 25 ns | 0 | **not_run** | step 65, not finished |
| `final/metrics.json` @ 25 ns | — | **not_run** | the run was at step 66 of 78 at 14:12 UTC |
| **the precheck on the submitted GDS** | pass | **not_run** | **the competition's actual bar** |
| the CI `precheck` / `gl_test` / `viewer` jobs | pass | **not_run** | the `custom_gds` workflow is unpushed |
| the protocol rates the shipped programs run at | the FAQ's named settings | **6,400 baud / 666.7 kHz SPI / 66.7 kHz I2C** | ❌ 2/3 of the target — the `.equ` constants are not re-derived |
| the shipped `submission/` GDS | the 25 ns design | **the 17 ns design** (digest `968d4d20…`) | ❌ **must be replaced before the push** |
| the deadline | 2027-01-19 11:59 UTC | **21 d 21 h 47 min remaining** | ✅ PASS |

---

## 10. Sources

| source | what it gives | when |
|---|---|---|
| `runs/wokwi/final/metrics.json` | the 17 ns baseline — every number in [§3.4](#34-the-17-ns-baseline-in-full--for-the-metrics-the-25-ns-run-has-not-reached-yet) | run finished 2026-12-28 01:49 UTC |
| `~/.jaisiu/flow-reruns/t25ns/runs/wokwi/57-openroad-stapostpnr/state_out.json` | the 25 ns measurement — every number in [§3.2](#32-the-25-ns-measurement-gate-by-gate) | STA step, mtime 2026-12-28 13:02:02 UTC |
| `~/.jaisiu/flow-reruns/t25ns/runs/wokwi/57-openroad-stapostpnr/summary.rpt` | the same numbers, human-readable — slow-corner row: setup **0**, hold **0**, ws **0.6722** | same |
| `~/.jaisiu/flow-reruns/t25ns/runs/wokwi/resolved.json` | `"CLOCK_PERIOD": 25` — flow-resolved | same run |
| `submission/SHA256SUMS`, `submission/DIGESTS.sha256` | the shipped artefacts' digests | committed `c0fcbae` |
| `tools/gdsread.py` | the TopMetal1 shape counts | measured 2026-12-28 14:11 UTC |
| `tools/check_pinned_actions.py`, `tools/check_tools_ref.py` | the repository's own CI guards — both exit 0 | measured 2026-12-28 14:11 UTC |
| the GitHub Actions API | the 100 runs, the job-level skip cascade, the 4 registered workflows | fetched 2026-12-28 14:03–14:15 UTC |
| <https://blog.janestreet.com/protocol-emulator-asic-competition/#faq> | every FAQ quotation in this document | fetched 2026-12-28 14:07 UTC |

### 10.1 How to re-check every claim in this document

```bash
cd /home/node/.jaisiu/workspace/tt-jane-street

# --- the 25 ns measurement, read from the artefact the final metrics file is built from
ssh ... piotro@172.17.0.1 'python3 -c "
import json
d=json.load(open(\"~/.jaisiu/flow-reruns/t25ns/runs/wokwi/57-openroad-stapostpnr/state_out.json\"))[\"metrics\"]
print(d[\"timing__setup_vio__count__corner:nom_slow_1p08V_125C\"])
print(d[\"timing__hold_vio__count\"])"'

# --- the equivalence: final/metrics.json IS the last step's metrics dict (17 ns baseline)
python3 - <<'PY'
import json
b = json.load(open('runs/wokwi/final/metrics.json'))
s = json.load(open('runs/wokwi/78-misc-reportmanufacturability/state_in.json'))['metrics']
assert set(b) == set(s) and not [k for k in b if b[k] != s[k]]
print('final/metrics.json == step 78 metrics dict: OK')
PY

# --- the shipped GDS is the 17 ns one
gunzip -c submission/tt_um_jane_street.gds.gz | sha256sum
sha256sum runs/wokwi/final/gds/tt_um_jane_street.gds
# both must print 968d4d20b015b44f810b546eb9c9a6df264ae2458d6cb6bfabe853286ccac217

# --- the committed metrics are the 17 ns ones
python3 -c "import json;print(json.load(open('submission/metrics.json'))['timing__setup_vio__count__corner:nom_slow_1p08V_125C'])"   # 151

# --- the four required links, the deadline, and the push command
grep -c -E 'timing-clock-relaxation|flow-rerun-25ns|custom-gds-submission|sram-macro-contingency' \
  docs/submission-readiness-2027-01-18.md
grep -n '2027-01-19 11:59:00 UTC' docs/submission-readiness-2027-01-18.md
grep -n 'git push origin master:main' docs/submission-readiness-2027-01-18.md

# --- the repository's own guards
python3 tools/check_pinned_actions.py && python3 tools/check_tools_ref.py
```

### 10.2 The companion documents

| document | the unit that wrote it |
|---|---|
| [`docs/timing-clock-relaxation.md`](timing-clock-relaxation.md) | the clock-relaxation unit — the FAQ clauses, the slack model, the five consequences |
| [`docs/flow-rerun-25ns.md`](flow-rerun-25ns.md) | the 25 ns re-run unit — the A/B proof and the measurement table |
| [`docs/flow-rerun-30ns.md`](flow-rerun-30ns.md) | the 30 ns contingency — blank, because the branch condition is false |
| [`docs/custom-gds-submission.md`](custom-gds-submission.md) | the custom-GDS unit — the action's real interface, and why `tt05` cannot work |
| [`docs/sram-macro-contingency.md`](sram-macro-contingency.md) | the SRAM unit — the measurement, and branch A taken |
| [`docs/TIMING-12-VIOLATIONS.md`](TIMING-12-VIOLATIONS.md) | the root cause: the cross-die instruction-memory mux |
| [`docs/PRECHECK-BLOCKERS.md`](PRECHECK-BLOCKERS.md) | the precheck's two historical blockers, and the measured PASS |
| [`docs/ENDGAME.md`](ENDGAME.md) | the definition of done |

---

*This document asserts no gate it has not measured. Where a result does not exist, it says `not_run`; where a number is a projection, it says so; and the one number this document exists to record — `timing__setup_vio__count__corner:nom_slow_1p08V_125C` = **0** at `CLOCK_PERIOD` = 25 ns — is quoted with its source file and its timestamp.*
