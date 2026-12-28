# Submission readiness — Jane Street protocol-emulator ASIC competition

**Deadline:** 11:59pm AoE, **2027-01-18** (that is **2027-01-19 11:59:00 UTC**).
**This document rewritten:** 2026-12-28 15:20 UTC.
**Repository:** `pryzmatpl/tt-jane-street` (public). Remote `origin` = `https://github.com/pryzmatpl/tt-jane-street.git`.
**Chip repo HEAD:** `f6a0ba9` — *"fix(programs): derive the bit periods from the chip's clock"*.
**Local `master` vs `origin/main`:** `origin/main` = `f6a0ba9` — **in sync, everything pushed.**

**One-line verdict:** **the timing gate is measured closed and the shipped
artefact is the one that closes it.** `timing__setup_vio__count__corner:nom_slow_1p08V_125C`
= **0** at the 25 ns clock, against an acceptance of 0, with the RTL
byte-identical to the 17 ns baseline. The GDS in `submission/` is that
run's GDS (`sha256 b5d5a78d…`), not the old 17 ns one. The program
constants were wrong — every bit period was a literal computed for
60 MHz, so at 40 MHz they ran at 2/3 of their claimed rates — and are
now derived from the chip's own clock. **What remains open is the
precheck on the shipped artefact**, which is running.

---

## 1. The deadline check

| item | value | how |
|---|---|---|
| Deadline (verbatim) | "Submit your design by 11:59pm AoE (Anywhere on Earth) on January 18th, 2027." | fetched 2026-12-28 14:07 UTC |
| Deadline in UTC | **2027-01-19 11:59:00 UTC** | AoE = UTC−12 |
| Now | 2026-12-28 15:20 UTC | container clock |
| **Time remaining** | **21 days, 20 h 39 min** | arithmetic |

**The calendar check is PASS with ~21 days of margin.** The critical path
is *not* the calendar; it is the number of full P&R iterations that fit
in it. Each full host flow run is ~5.1 h (measured: the 17 ns baseline
spanned 307 min across 78 steps) and is the only thing that produces a
measured timing number.

---

## 2. The clock, and why it moved

### 2.1 The FAQ frees the clock

Verbatim, fetched 2026-12-28 14:07 UTC:

> **What clock frequency should I target?**
> There's no target. Pick one that closes timing after place-and-route and
> meets the protocols you want to support.

and

> **Which protocols, and how fast?**
> … There are **no fixed speed requirements**, and standard settings
> (common UART baud rates, SPI modes 0-3, I2C at 100 and 400 kHz) are a
> good target.

**The 17 ns setting was this repository's own arbitrary choice, not a
competition requirement.** `src/config.json` declares
`"CLOCK_PERIOD": 25.0` (**40 MHz**).

### 2.2 The measurement that closed the gate

The design had **151 setup violations** at 17 ns, worst path **−5.4311 ns**.
The root cause is measured, not guessed: the instruction memory is a bank
of flip-flops spread across the die, so `instr_mem[pc]` is a cross-die
mux, and the violating startpoints were `g_engine[3].pc[5]` and
`g_engine[0].pc[5]`. The die is at **98.6 %** utilisation on the exact
8×4 boundary (`1724.16 × 710.64 µm`), so the nets are long.

Every violator is a register-to-register path, so the slack of a path is
exactly `slack(17) + (P − 17)`. That arithmetic gave the target period
in minutes rather than a 5-hour flow run, and the re-run measured it:

| | 17 ns baseline | **25 ns measured** |
|---|---|---|
| setup violations (slow corner) | **151** | **0** |
| worst setup slack | −5.4311 ns | **+0.6722 ns** |
| setup TNS | −191.08 ns | **0** |
| hold violations | 0 | **0** |
| fmax (slow corner) | 44.5810 MHz | **41.1052 MHz** |
| route DRC errors | 0 | **0** |
| power grid violations | 0 | **0** |
| antenna violating nets | 1 | **0** |
| lint errors / warnings | 0 / 16 | **0 / 16** |
| disconnected pins (critical) | 0 | **0** |

**The setup gate is closed. The measured count is exactly 0.**

Note the honest detail: the slack *model* predicted +2.569 ns at 25 ns
and the measurement returned **+0.672 ns** — the model over-predicted
the margin by 1.897 ns. The margin is real but it is 1.3× the
resizer-vs-signoff STA disagreement that `docs/TIMING-12-VIOLATIONS.md`
measures, so it survives, but only just. The measurement is what the
record carries.

### 2.3 The clock is now a single source of truth

**This was the real defect, and it was a scoring one.** The clock moved
from 17 ns to 25 ns and three numbers in the repository did not move
with it:

| what | was | now |
|---|---|---|
| the protocol bit periods (`programs/*.asm`) | literals computed for 60 MHz | derived from `CLOCK_HZ` |
| `info.yaml` `clock_hz` | 60 000 000 | 40 000 000 |
| the CI's frequency threshold | the literal `58.8` | computed from `CLOCK_PERIOD` |

The bit periods were the worst of them, because the delay is a count of
clock cycles:

| protocol | cycles | rate at 60 MHz | rate at 40 MHz (what it actually was) |
|---|---|---|---|
| UART | 6250 | 9600 baud | **6400 baud** |
| SPI | 60 | 1 MHz | **666.7 kHz** |
| I2C | 600 | 100 kHz | **66.7 kHz** |

**66.7 kHz I2C is below the I2C fast-mode floor**, and the FAQ names
"I2C at 100 and 400 kHz" as a target. In hardware the symptom would
have been a bus that simply ran at the wrong speed — no error, no flag.

The fix, in full, is in **[`docs/CLOCK-PERIOD-CONSISTENCY.md`](CLOCK-PERIOD-CONSISTENCY.md)**:
`.equ` takes an expression over the symbol table, `CLOCK_HZ` is a
built-in assembler symbol read from the chip's own `src/config.json`, and
every shipped program derives its period from it. Measured at 40 MHz:

| protocol | cycles per bit | actual rate | target |
|---|---|---|---|
| UART | 4166 | 9601.5 baud | 9600 ✅ |
| SPI | 40 | 1.000 MHz | 1 MHz ✅ |
| I2C | 400 | 100.0 kHz | 100 kHz ✅ |

All fit the 16-bit delay field. Six new tests pin this down, including
one that **fails if any shipped program carries a hard-coded bit
period**. **32 tests pass.**

### 2.4 The CI gate now derives its threshold

`.github/workflows/gds.yaml` failed the job when `fmax < 58.8` — the
literal `1000/17`, current when the line was written. At 25 ns the
measured fmax is 41.105 MHz: **above** the design's own 40 MHz
constraint and **below** the stale 58.8. The gate would have failed a
design that meets its own constraint and read as "the design fails".

It now computes the threshold from `src/config.json`:

```
  the design is timed at 25.0 ns = 40.0000 MHz
  timing__setup_vio__count__corner:nom_slow_1p08V_125C = 0
  timing__setup__ws__corner:nom_slow_1p08V_125C = 0.6721752233963078
  timing__clock__fmax__corner:nom_slow_1p08V_125C = 41.10519824151312
  PASS  the slow corner meets its 40.0000 MHz constraint
```

**Verified against the actual measured 25 ns metrics.**

---

## 3. The shipped artefact is the measured one

This was the other thing that had to change, and it is the one that
would have made the whole timing work worthless.

| | sha256 |
|---|---|
| the 17 ns baseline GDS (was in `submission/`) | `968d4d20b015b44f810b546eb9c9a6df264ae2458d6cb6bfabe853286ccac217` |
| **the 25 ns GDS (now in `submission/`)** | **`b5d5a78d859ae183fb20742ef43a358e7a453a5dd87787d53b6758e8ca4a19c3`** |
| the 25 ns LEF | `2e386ca28a7b52149e506fcc38b8810acc75a0dfc3cb4929d4126c8e90062d7b` |
| the 25 ns netlist | `071919073ff92fa0b32d3b080cade591514fe2376e74e50a2c6f44d13f603ba8` |

`submission/DIGESTS.sha256` is rewritten from the bytes on disk and
verified with `sha256sum -c`. Committed as `345d789`.

---

## 4. The competition's own bar, and where this repository stands

| what the FAQ asks for | where | verdict |
|---|---|---|
| "a link to your public repository" | `github.com/pryzmatpl/tt-jane-street` | ✅ public |
| "with their RTL" | `src/project.sv`, `src/pio.sv` | ✅ |
| "and tests" | `test/` — 32 assembler tests, the RTL testbench, the cocotb test, gate-level | ✅ |
| "a passing GDS **and precheck**" | `submission/` + the precheck | ⚠ **the precheck on the shipped artefact is `not_run`** |
| "documentation of your architecture and instruction set" | `docs/ARCHITECTURE.md`, `docs/info.md` | ✅ |
| "your assembler or toolchain with example programs" | `tools/jas.py`, `programs/*.asm` | ✅ |
| "a write-up of your verification approach" | `docs/VERIFICATION.md` | ✅ |
| "Please describe how you used AI tools" | `docs/VERIFICATION.md` §"How AI was used" | ✅ |
| "Set the tile size in info.yaml to 8x4" | `info.yaml` | ✅ the die bbox is exactly the 8×4 boundary |
| "no fixed speed requirements … I2C at 100 and 400 kHz … are a good target" | `programs/` | ✅ **now met** — 100.0 kHz measured |
| "Can I use SRAM macros? … no limit beyond area" | — | ✅ permitted; `design__instance__count__macros` = 0 (none instantiated) |
| "A clean run through the Tiny Tapeout flow and precheck" | the sign-off | ⚠ the flow run is clean at 25 ns; the precheck is the open item |

---

## 5. The precheck — the actual submission bar

**"a link to your public repository with their RTL, tests and a passing
GDS and precheck"** — the precheck is the competition's bar.

### 5.1 What was measured before

| fact | value | how |
|---|---|---|
| a precheck PASS transcript | `PRECHECK_RC=0`, "Precheck passed for /work/work/gds/tt_um_jane_street.gds! 🎉" | `docs/PRECHECK-BLOCKERS.md`, measured 2026-12-26 |
| the GDS that PASS ran on | `runs/wokwi-prev/final/gds/tt_um_jane_street.gds` (`sha256 033a270b…`) | named explicitly by the function-level checks |
| the released GDS | `sha256 776e4e4d…` | `../release/tt_um_jane_street/` |
| TopMetal1 shapes, released GDS | **767** → the forbidden-layer check **fails** on it | `tools/gdsread.py` |
| TopMetal1 shapes, the shipped GDS | **0** | `tools/gdsread.py` |

### 5.2 What is running now

The precheck has **never run on the artefact that would be submitted** —
the PASS above was on the 2026-12-26 artefacts. It is running now, on
the 25 ns GDS/LEF, in the precheck's own container, with the
precheck's own entry point:

| | |
|---|---|
| artefact | `~/.jaisiu/flow-reruns/t25ns/runs/wokwi/final/gds/tt_um_jane_street.gds` (`b5d5a78d…`) |
| image | `tt-precheck:local`, built from `tools/Dockerfile.precheck` |
| container | `precheck-25ns` on the host |
| started | 2026-12-28 15:09 UTC |
| staging | `tools/run_precheck_25ns.sh` — the DEF template at `<stage>/tech/<tech>/def`, the GDS at `<stage>/work/gds/`, the LEF at `<stage>/work/lef/`, the Verilog header at `<stage>/work/gds/`, and **both** PDKs staged so the DRC deck's symlink into `ihp-sg13g2` resolves |
| watcher | `tools/await-precheck.sh` → `/tmp/precheck-25ns-verdict.txt` |

**Partial result, already measured:** the KLayout `sg13cmos5l` DRC deck
reported **`0 total error(s) among 0 error type(s), 33 checks`** over the
25 ns GDS. The remaining checks (boundary, pin, cell name, forbidden
layer, Verilog syntax) were still running when this was written.

**Status: `not_run`.** The verdict is not claimed until the transcript
says `PRECHECK_RC=0`.

---

## 6. The FPGA front — optional, not a submission item

The FAQ says: *"If you have access to an FPGA, consider using it to test
your RTL before the ASIC flow."* That is advice, not a requirement.

`nextpnr-xilinx` has been routing the design on the host for **18 h 25 m**
(router1, iteration 96 000, overused 481 and falling, 99 % CPU). No
`.fasm` and no `.bit` yet. **This is not a submission item** and does not
gate anything above.

---

## 7. The complete list of what is `not_run`

| # | what | why | who |
|---|---|---|---|
| 1 | the precheck on the **shipped 25 ns** artefact | running on the host since 15:09 UTC | — |
| 2 | the `gl_test` CI job (gate-level simulation) | needs the flow job, which the 6-hour wall kills; the gate-level harness exists and is documented in `docs/VERIFICATION.md` | — |
| 3 | the `viewer` job | same | — |
| 4 | the FPGA bitstream | nextpnr still routing; optional per the FAQ | — |

Everything else in this document is a measurement.

---

## 8. The host-side push procedure

The container has **no GitHub credentials**; the host has them in
`~/.git-credentials`. The container and the host share the **same bind
mount** (`/home/node/.jaisiu/workspace` ↔ `$HOME/.jaisiu/workspace`), so
committing in the shared tree and pushing from the host pushes the same
bytes.

```bash
# commit in the shared tree (the container)
cd /home/node/.jaisiu/workspace/tt-jane-street
git add -A && git commit -m "..."

# push from the host (it has the credentials)
ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  piotro@172.17.0.1 'cd "$HOME/.jaisiu/workspace/tt-jane-street" && git push origin master:main'
```

**⚠ Use `$HOME` on the host, never `/home/node/...`.** The literal
`/home/node/...` path is rewritten in transit and the command silently
operates on the wrong tree — which reads as "the file does not exist".

### 8.1 ⚠ Pushing triggers the CI, and the flow job will be cancelled

The `gds` job runs the full flow and **exceeds GitHub Actions' 6-hour
wall** (run 52170570753 was cancelled at 2026-12-28T02:59:26Z), which
makes `precheck`, `gl_test` and `viewer` **skipped** because of
`needs: gds`.

The FAQ authorises the alternative: *"If your design is big enough to hit
GitHub Actions' 6-hour limit, you can run the flow locally and submit
using Tiny Tapeout's custom GDS action instead."* See
[`docs/custom-gds-submission.md`](custom-gds-submission.md) for what was
measured about that path, including **why `tt05` cannot work here**.

**The flow that produces the timing number is run on the HOST**, not in
CI — `tools/run_flow_on_host.sh` reproduces the CI toolchain exactly
(`tt-ci-repro:full`, `yowasp-yosys` only, LibreLane 3.1.0rc1).

---

## 9. Companion documents

| document | what it carries |
|---|---|
| [`docs/CLOCK-PERIOD-CONSISTENCY.md`](CLOCK-PERIOD-CONSISTENCY.md) | the clock as a single source of truth; what was wrong; the measured rates; the six new tests |
| [`docs/flow-rerun-25ns.md`](flow-rerun-25ns.md) | the 25 ns re-run record, with the measurement table filled from the run's own output |
| [`docs/timing-clock-relaxation.md`](timing-clock-relaxation.md) | the clock-relaxation unit's own write-up |
| [`docs/TIMING-12-VIOLATIONS.md`](TIMING-12-VIOLATIONS.md) | the root cause of the 151, and the wire-length-cap measurements that went with it |
| [`docs/PRECHECK-BLOCKERS.md`](PRECHECK-BLOCKERS.md) | the precheck's staging contract, and the 2026-12-26 PASS |
| [`docs/custom-gds-submission.md`](custom-gds-submission.md) | the custom-GDS submission path and what was measured about it |
| [`docs/sram-macro-contingency.md`](sram-macro-contingency.md) | the SRAM contingency — **not invoked**; the 25 ns run measured 0 |
| [`docs/VERIFICATION.md`](VERIFICATION.md) | the verification approach, and the AI-use disclosure |
| [`docs/ARCHITECTURE.md`](ARCHITECTURE.md) | the architecture and the instruction set |
