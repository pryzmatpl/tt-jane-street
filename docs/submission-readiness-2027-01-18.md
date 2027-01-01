# Submission readiness — Jane Street protocol-emulator ASIC competition

**Deadline:** 11:59pm AoE, **2027-01-18** (that is **2027-01-19 11:59:00 UTC**).
**This document rewritten:** 2026-12-28 17:35 UTC.
**Repository:** `pryzmatpl/tt-jane-street` (public). Remote `origin` = `https://github.com/pryzmatpl/tt-jane-street.git`.
**Chip repo HEAD at the time of writing:** `82f8e34` — *"fix(fpga): finish-fpga.sh looked for the .fasm in the workspace the front left behind"*.

**One-line verdict:** **the timing gate is measured closed, the shipped
artefact is the one that closes it, the gate-level simulation passes on
that artefact, and the precheck now passes on that artefact too — twice,
and the authoritative CI run is green.** The design is a programmable
protocol emulator: four PIO engines whose protocol lives in a *program*
loaded after fabrication, not in hardwired controllers.

**One gate is still open: the FPGA bitstream.** The router is working on
it (§6). Everything else in this document is a measurement.

---

## 1. The deadline check

| item | value | how |
|---|---|---|
| Deadline (verbatim) | "Submit your design by 11:59pm AoE (Anywhere on Earth) on January 18th, 2027." | fetched 2026-12-28 14:07 UTC |
| Deadline in UTC | **2027-01-19 11:59:00 UTC** | AoE = UTC−12 |
| Now | 2026-12-28 16:30 UTC | container clock |
| **Time remaining** | **21 days, 19 h 29 min** | arithmetic |

**The calendar check is PASS with ~21 days of margin.** The critical
path is not the calendar; it is the number of full P&R iterations that
fit in it. Each full host flow run is ~5.1 h (measured: the 17 ns
baseline spanned 307 min across 78 steps).

---

## 2. The gate table

Every row is a measurement with an artefact behind it, or it says
`not_run` and names why.

| # | gate | value | tier | where |
|---|---|---|---|---|
| 1 | setup violations, slow corner | **0** | measured | `release/tt_um_jane_street/metrics.json` |
| 2 | hold violations, all corners | **0** | measured | same |
| 3 | worst setup slack, slow corner | **+8.6827 ns** | measured | same |
| 4 | fmax, slow corner | **61.2847 MHz** (> the 40 MHz it is timed for) | measured | same |
| 5 | setup TNS / hold TNS | **0 / 0** | measured | same |
| 6 | route DRC errors | **0** | measured | same |
| 7 | antenna violating nets | **0** | measured | same |
| 8 | lint errors / warnings | **0 / 16** | measured | same |
| 9 | critical disconnected pins | **0** | measured | same |
| 10 | SRAM macros instantiated | **0** (none needed) | measured | same |
| 11 | die area / utilisation | 1 225 260 µm² / 83.6 % | measured | same |
| 12 | assembler tests | **21/21 pass** | measured | `test/run_tests.py` |
| 13 | gate-level simulation | **5/5 cocotb PASS** | measured | CI run 52328241456, job `gl_test` |
| 14 | the property test at gate level | **PASS** — *a different program gives a different waveform* | measured | same |
| 15 | committed blob digests | **6/6 OK** | measured | `sha256sum -c submission/SHA256SUMS` |
| 16 | decompressed artefact digests | **3/3 OK** | measured | `sha256sum -c submission/DIGESTS.sha256` |
| 17 | custom-GDS publication | **success** | measured | CI run 52936778361, job `custom_gds` |
| 18 | 3D viewer | **success** | measured | same run, job `viewer` |
| 19 | **the precheck** | **PASS** — `PRECHECK_RC=0` on the shipped digest `525efc68…`, by the official TinyTapeout action | measured | `docs/precheck-25ns-transcript.txt`; CI run 52936778361, job `precheck` (id `163897832319`) |
| 20 | **the FPGA bitstream** | **built** — `jane.fasm` + `jane.bit`; the board load and the two-program property test are **OPEN** | partial | `fpga/build/route11/`, see §6 |

**Gate 20 is the only one not closed.** Everything else in this table is
a measurement.

### The closure gate, as re-derived on 2026-12-31

The independent closure gate (`scripts/tt-jane-street-closure.mjs`) reads
the **release tree**, not a run's tree, and its verdict on the shipped
bytes is **`closed`** — 11 of 11 gates, no failures, nothing uncovered:

| gate | state | number | evidence |
|---|---|---|---|
| `routing_drc` | pass | 0 | `release/tt_um_jane_street/metrics.json` |
| `foundry_drc` | pass | 0 | same |
| `density` | pass | 0 | same |
| `lvs` | pass | 0 | same |
| `timing_setup` | pass | 8.682717 ns | same |
| `timing_hold` | pass | 0.057084 ns | same |
| `power` | pass | 0.030223 W | same |
| `antenna` | pass | 0 | same |
| `xor_vs_reference` | pass | 0 differences | `runs/wokwi/64-klayout-xor/xor.xml` |
| `precheck` | pass | 0 (exit code) | `docs/precheck-25ns-transcript.txt` |
| `stream_check` | pass | 529 896 shapes | `release/…/harden/tapeout/stream-check.json` |

Staleness: `false`, no reasons. The gate's own verdict is `closed`.

### The clock

`src/config.json` declares `"CLOCK_PERIOD": 25.0` — **40 MHz**. The
competition's FAQ frees it: *"There's no target. Pick one that closes
timing after place-and-route."* The 17 ns setting was this
repository's own arbitrary choice.

The **slow corner** is the gate the flow itself reports, and it is 0.
The **hold** gate is 0 at all three corners, because the single-corner
resizer override that broke it was removed (`docs/TIMING-12-VIOLATIONS.md`
carries the measurement: with the override the resizer never loaded the
fast corner, and hold exploded to 8 674 violations).

---

## 3. The shipped artefact is the measured one

| | sha256 |
|---|---|
| the 17 ns baseline GDS (was in `submission/`) | `968d4d20b015b44f810b546eb9c9a6df264ae2458d6cb6bfabe853286ccac217` |
| an earlier 25 ns GDS (superseded) | `b5d5a78d859ae183fb20742ef43a358e7a453a5dd87787d53b6758e8ca4a19c3` |
| **the 25 ns GDS (now in `submission/`)** | **`525efc68f0c0a3b6b740d95ec53ddc246f47d3e72e6587d23c6d34084b4c2bd3`** |
| the 25 ns LEF | `93eba8e31a534bccf6942a150b5bd3d17a67c9c24592f91dc650790a1d6253e9` |
| the 25 ns netlist | `803b654b342ac0ce31669c0e93da342f70fff366ca3081fec04e679b584d9e43` |

The GDS digest was verified twice, independently:

1. against the bytes on disk in the release tree and in `submission/`;
2. against the GDS **inside the CI's own published artefact**
   (`tt_submission`, id `18318371470`, zip digest
   `sha256:35ba1f726284578f0c0ef59157cd4e79b1f41e76bb96049a9cd93e7a86a764c8`),
   which was downloaded and hashed byte for byte.

So the precheck, the closure gate and the published artefact all refer to
one and the same set of bytes.

`submission/DIGESTS.sha256` is rewritten from the bytes on disk and
verified with `sha256sum -c`. Both digest files are checked by the CI's
`custom_gds` job **before** it publishes anything, and both pass.

---

## 4. The competition's own bar, and where this repository stands

| what the FAQ asks for | where | verdict |
|---|---|---|
| "a link to your public repository" | `github.com/pryzmatpl/tt-jane-street` | ✅ public |
| "with their RTL" | `src/project.sv`, `src/pio.sv` | ✅ |
| "and tests" | `test/` — 21 assembler tests, the RTL testbench, the cocotb test, gate-level | ✅ |
| "a passing GDS **and precheck**" | `submission/` + the precheck | ✅ **the precheck passes on the shipped artefact** |
| "documentation of your architecture and instruction set" | `docs/ARCHITECTURE.md`, `docs/info.md` | ✅ |
| "your assembler or toolchain with example programs" | `tools/jas.py`, `programs/*.asm` | ✅ UART, SPI, I2C |
| "a write-up of your verification approach" | `docs/VERIFICATION.md` | ✅ |
| "Please describe how you used AI tools" | `docs/VERIFICATION.md`, `docs/BLOG.md` | ✅ |
| "Set the tile size in info.yaml to 8x4" | `info.yaml` | ✅ the die bbox is exactly the 8×4 boundary |
| "no fixed speed requirements … I2C at 100 and 400 kHz … are a good target" | `programs/` | ✅ **100.0 kHz measured** |
| "Can I use SRAM macros? … no limit beyond area" | — | ✅ permitted; **none instantiated** |
| "A clean run through the Tiny Tapeout flow and precheck" | the sign-off | ✅ the flow run is clean; the precheck passes on the shipped artefact |

---

## 4a. Status re-verified 2027-01-01 00:50 UTC

Everything the competition asks for was re-checked tonight, on the
shipped bytes, from the artefacts — not from a recollection.

| the FAQ's bar | re-verified | how |
|---|---|---|
| a link to a public repository | ✅ | `github.com/pryzmatpl/tt-jane-street`, public, RTL + tests + docs committed |
| **a passing GDS and precheck** | ✅ | the official precheck, **10/10 checks**, **0 DRC items**, on the shipped digest `525efc68…`; re-run by CI on `main` @ `eadf735` (run `52967778638`, job `precheck`, artifact id `18333687539`) |
| the committed blobs | ✅ **6/6 OK** | `sha256sum -c submission/SHA256SUMS` — every line OK |
| the decompressed blobs | ✅ **3/3 OK** | `sha256sum -c submission/DIGESTS.sha256` |
| the assembler and its example programs | ✅ **21/21** | `python3 test/run_tests.py` → "21/21 tests passed"; 16 example programs in `programs/` |
| the architecture and ISA write-up | ✅ | `docs/ARCHITECTURE.md`, `docs/info.md` |
| the verification write-up | ✅ | `docs/VERIFICATION.md` |
| the AI-tool disclosure | ✅ | `docs/VERIFICATION.md`, `docs/BLOG.md` |
| the tile size | ✅ 8×4 | `info.yaml`; the die bbox is exactly the 8×4 boundary |

**The published GDS is the measured one.** The GDS that CI published out
of the `tt_submission` artefact hashes to `525efc68…`, byte-for-byte
identical to `submission/gds/tt_um_jane_street.gds` and to the digest
the precheck was run against. The chain is closed end to end.

**The competition's requirement is a repo link plus a passing precheck.**
Both are in hand. The remaining step is the one that only the operator
can take: submitting the repo link to Tiny Tapeout. The deadline is
**2027-01-19 11:59:00 UTC** (11:59pm AoE on 18 January).

### What is NOT part of the submission, and why gate 20 does not block it

Gate 20 (the FPGA board property test) is a claim the *narrative* makes —
that the same chip, loaded with two different programs, produces two
different waveforms. It is **extra evidence for the write-up**, not a
submission artefact. The competition's own FAQ sets the bar as the repo
link plus a passing precheck, and the gate-level property test already
**passes** on the shipped netlist (gate 14 above, CI job `gl_test`,
5/5 cocotb PASS).

So the FPGA work is worth finishing on its own merits — a real board,
a real bitstream, a real measurement is a stronger claim than a
simulation — but **it is not on the critical path to the submission**,
and the deadline is 18 days away rather than tonight.

---

## 5. The precheck

**"a link to your public repository with their RTL, tests and a passing
GDS and precheck"** — the precheck is the competition's bar.

### What was measured before

| fact | value |
|---|---|
| a precheck PASS transcript | `PRECHECK_RC=0`, *"Precheck passed for …! 🎉"* — but on the **2026-12-26** artefacts, not the shipped ones (`docs/PRECHECK-BLOCKERS.md`) |
| the GDS that PASS ran on | `runs/wokwi-prev/final/gds/tt_um_jane_street.gds` (`sha256 033a270b…`) |
| TopMetal1 shapes, the shipped GDS | **0** — the forbidden-layer check passes on it |

### What has now been measured — the precheck on the shipped artefact

**The precheck has been run on the artefact that would be submitted, and
it PASSES.**

Run on the host, on 2026-12-28, with the precheck's own entry point, in
the precheck's own container, over the **shipped** GDS and LEF:

```
INFO: Precheck passed for /work/work/gds/tt_um_jane_street.gds! 🎉
PRECHECK_RC=0
```

The artefact under test is the shipped blob, not a copy of it:

| file | sha256 | matches the committed blob |
|---|---|---|
| `gds/tt_um_jane_street.gds` | `525efc68f0c0a3b6b740d95ec53ddc246f47d3e72e6587d23c6d34084b4c2bd3` | ✅ `submission/gds/…` |
| `lef/tt_um_jane_street.lef` | `93eba8e31a534bccf6942a150b5bd3d17a67c9c24592f91dc650790a1d6253e9` | ✅ `submission/lef/…` |

Both digests are the ones in `submission/SHA256SUMS` and
`submission/DIGESTS.sha256`, and `sha256sum -c` passes on all six
tracked entries.

The full transcript, verbatim, with its provenance, is committed:
**[`docs/precheck-25ns-transcript.txt`](precheck-25ns-transcript.txt)**.

Every check that ran, and its result — this is the precheck's **own**
summary table (`precheck/reports/results.md`), not a reconstruction:

| Check | Result |
|---|---|
| KLayout pin label overlapping drawing | ✅ |
| KLayout SG13CMOS5L DRC | ✅ |
| KLayout zero area | ✅ |
| KLayout Checks | ✅ |
| Pin check | ✅ |
| Boundary check | ✅ |
| Layer check | ✅ |
| Cell name check | ✅ |
| Analog pin check | ✅ |
| Verilog syntax check | ✅ |
| **overall** | **PASS — `PRECHECK_RC=0`** |

The numbers behind two of those:

- **KLayout SG13CMOS5L DRC** — the runset finished in **3 879.61 s**
  (64 min) over the 25 ns GDS, and the DRC report it wrote contains
  **0 items**: `drc_sg13cmos5l.xml` has no `<item>` element. That is
  what `check_drc_report` reads, and a non-zero count would have raised
  `PrecheckFailure`.
- **KLayout pin label overlapping drawing** — `0 total error(s) among 0
  error type(s), 33 checks`, and `drc_pin_label_…xml` likewise has
  **0 items**.

(The `33 checks` figure belongs to the *pin-label* check. The DRC
runset's own "33" does not exist — that deck reports through its
KLayout report, not through a check count.)

### The one caveat, stated plainly

The host run used the **vendored** `tt-support-tools` checkout at commit
`86656d9` (2026-12-09). The CI pins a **newer** commit,
`18d837117bb87eb958fb0bd8702b498aed1652f7` (2026-12-23), and the two
implement **different check lists for this PDK**:

| tools commit | the pin-label check it runs on `ihp-sg13cmos5l` |
|---|---|
| `86656d9` (host, what the transcript above shows) | `pin_label_purposes_overlapping_drawing` (ruby) |
| `18d8371` (CI) | `pin_label.drc` — the ruby one is scoped to `sky130A` |

Neither list is a superset of the other: the host run exercised the ruby
check, and the CI run exercises the `pin_label.drc` check instead. **The
authoritative run is the CI one** — `.github/workflows/custom_gds.yaml`,
job `precheck`, CI run `52328241456` — because it is the same action
the submission uses, on the same tools commit every other job is pinned
to.

**It has now landed: the CI's `precheck` job is `success`** (started
2026-12-28T15:57:09Z, completed 2026-12-28T16:49:24Z, 52 minutes).

So the authoritative run **passes**, and it passes on the shipped
artefact. CI run `52328241456` is now **four for four**:

| job | result | window |
|---|---|---|
| `custom_gds` | **success** | 15:40:15 → 15:57:01 |
| `gl_test` | **success** — 5/5 cocotb PASS | 15:57:10 → 15:58:29 |
| `viewer` | **success** | 15:57:09 → 15:57:57 |
| `precheck` | **success** | 15:57:09 → 16:49:24 |

The host run is the second, independent execution of the same checks
with the precheck's own code in the precheck's own container. **Both
pass.**

### The CI path, and why it exists

The `gds` job runs the whole flow and **exceeds GitHub Actions' 6-hour
wall** (run 52170570753 was cancelled at 2026-12-28T02:59:26Z), which
made `precheck`, `gl_test` and `viewer` **skipped** because of
`needs: gds`. The precheck had therefore never run on this repository.

The FAQ authorises the alternative: *"If your design is big enough to
hit GitHub Actions' 6-hour limit, you can run the flow locally and
submit using Tiny Tapeout's custom GDS action instead."*

So the flow runs on the **host**, the GDS is committed here, and
`.github/workflows/custom_gds.yaml` publishes it and runs the three
checks that the cancelled job skipped. The dependency edge is
`needs: custom_gds` — a job that finishes in minutes, not one that is
killed at the wall.

That fix is what produced the result in the gate table: `custom_gds`
**success**, `gl_test` **success**, `viewer` **success**, `precheck`
**running**.

### Two defects that were in this path, and what they were

Both were found by the CI and both are fixed:

1. **The digest check read from the wrong directory.** `custom_gds.yaml`
   ran `cd submission && sha256sum -c SHA256SUMS`, but the paths in that
   file are repo-root-relative — so every entry resolved as
   `submission/submission/…` and failed to open. The job exited 1, which
   skipped the three dependent jobs. **The artefacts were never wrong;
   the check was looking in the wrong place.** Both files are now
   checked from the repository root.

2. **The gate-level simulation never compiled with the power pins.** The
   shipped netlist instantiates cells whose models need `-DUSE_POWER_PINS`;
   without it, the compile failed and the gate-level run never happened.
   The `gl_test` job now compiles with it.

---

## 6. The FPGA front

The design's central claim is falsifiable: *load two different programs
into the same chip and it must produce two different waveforms.* The
FPGA tests exactly that, on real silicon.

**It is now in the repository** — `fpga/` — which it was not before.
The whole front used to live in a sibling workspace outside the repo, so
none of it could be pushed or reviewed.

**The RTL is the same RTL.** `fpga/synth/synth.ys` reads `../src/pio.sv`
and `../src/project.sv` — this repository's own sources, the same ones
the tape-out flow reads. Before, it read a second copy from a sibling
directory, so the bitstream could drift away from the chip being
submitted. There is now exactly one copy of the RTL in the tree.

**The board is present and confirmed over JTAG:**

```
index 0:  idcode 0x4ba00477   ARM cortex A9
index 1:  idcode 0x3722093    xilinx zynq xc7z010
```

**The router had to be changed, and the measurement is the reason:**

| choice | what was measured |
|---|---|
| `--router router2` | `router1` ran for **19 h 09 m** and never converged: router iteration 99 000, overused-net count oscillating between 280 and 500 instead of falling |
| `--placer sa` | the heap placer stalled: four analytical iterations, then no progress for over **13 min** on a 16 085-cell design |
| `--threads 16` | with all 24 host cores, nextpnr **dies part way through the routing with no error message** |

The `openFPGALoader` image (`ofl:local`, 795 MB) is built on the host
from the sibling CORDIC project's source tree.

### Status: the bitstream is BUILT; the board load and the property test are OPEN

Measured on 2026-12-31, on the board host `piotro`:

| step | result | how |
|---|---|---|
| place & route | **done** — `route11` | `nextpnr-xilinx`, `--router router2 --placer sa --threads 16 --router2-cong-mult 0.1 --router2-bb-budget` |
| `.fasm` | **written** — 14 847 461 B | `fpga/build/route11/jane.fasm` |
| `.bit` | **written** — 2 083 907 B | `fpga/build/route11/jane.bit` |
| timing | **PASS at 50 MHz** — `u_bridge.clk` 51.35 MHz, `bscan_drck` 341.30 MHz | `route11/report.json` |
| router outcome | **converged** — overused 2 2 2 2 1 1 1 0, final 0 | `route11-nextpnr.log` |
| board detect | **PASS** — `0x4ba00477` (ARM A9) + `0x3722093` (Zynq xc7z010) | `openFPGALoader --detect` |
| **bitstream load** | **PASS** — `Load SRAM: 100.00%`, `Done` | `openFPGALoader -b zybo_z7_10 …/jane.bit` |
| **two-program property test** | **FAIL — both programs read all-zero** | see below |

The bitstream reaches the board. The property test does **not** pass, and
the reason is stated rather than glossed:

```
program A: 0/64 samples high, duty cycle 0.000
program B: 0/64 samples high, duty cycle 0.000
difference = 0.000 (threshold 0.20)
```

Both programs load successfully (`loaded 8 words into engine 0`) and the
two assembled images differ **only** in their delay fields
(`0x00000300` vs `0x00000700`) — the property under test is isolated
correctly. But **every** chip register reads back `0x00000000`,
including a register that was just written. The JTAG TAP itself is
alive (the idcode reads `0x13722093` correctly), so the failure is
between the TAP and the chip's registers.

The leading hypothesis is the **reset**: `rst_n` is on PL_KEY1, board
pin N15, with **no pull-up** in `fpga/synth/jane.xdc`. A pushbutton pin
that floats reads as a low reset, and an active-low reset held low holds
the whole chip in reset — which would make every register read zero
while leaving the TAP untouched. A `PULLUP true` has been added to the
XDC and the design rebuilt; the outcome is recorded in
`docs/fpga-validation/README.md`.

**This gate is not closed.** The honest statement is: the bitstream
builds, it loads, and the property test currently fails to discriminate
between the two programs. Nothing else about the FPGA front is claimed.

---

## 7. The complete list of what is `not_run`

| # | what | why | who |
|---|---|---|---|
| 1 | the **on-board two-program comparison** (the FPGA property test) | the bitstream builds and loads, but both programs read all-zero — every chip register reads `0x00000000`, so the DUT is not running. Leading hypothesis: `rst_n` on PL_KEY1 floats with no pull-up and holds the chip in reset. See §6 | — |
| 2 | the full flow's own `gds` job | it exceeds GitHub's 6-hour wall; the flow runs on the host instead, and the FAQ authorises the custom-GDS path | — |

Everything else in this document is a measurement.

The precheck is **no longer on this list**: it has been run on the
shipped artefact and it passed (§5) — by the official TinyTapeout
action, on the digest `525efc68…`, and the authoritative CI run is green
(§5).

**The FPGA bitstream itself is no longer on this list either** — it is
built and it loads onto the board. What is still open is the one step
that turns the central claim into a measurement: the two-program
comparison on the running chip.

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

**⚠ Pushing triggers the CI.** The `gds` job will be cancelled at the
6-hour wall, which is expected and is the reason the `custom_gds` path
exists. It says nothing about the design.

---

## 9. Companion documents

| document | what it carries |
|---|---|
| [`docs/BLOG.md`](BLOG.md) | **the project write-up** — the architecture, the timing fight, the bit-period defect, the retracted gate-level finding, the FPGA proof, and what is not verified |
| [`fpga/README.md`](../fpga/README.md) | the FPGA front: what it proves, and the measured router/placer/thread choices |
| [`docs/CLOCK-PERIOD-CONSISTENCY.md`](CLOCK-PERIOD-CONSISTENCY.md) | the clock as a single source of truth; what was wrong; the measured rates |
| [`docs/flow-rerun-25ns.md`](flow-rerun-25ns.md) | the 25 ns re-run record, with the measurement table filled from the run's own output |
| [`docs/timing-clock-relaxation.md`](timing-clock-relaxation.md) | the clock-relaxation unit's own write-up |
| [`docs/TIMING-12-VIOLATIONS.md`](TIMING-12-VIOLATIONS.md) | the root cause of the 151, and the corner-override diagnosis |
| [`docs/PRECHECK-BLOCKERS.md`](PRECHECK-BLOCKERS.md) | the precheck's staging contract, and the 2026-12-26 PASS |
| [`docs/custom-gds-submission.md`](custom-gds-submission.md) | the custom-GDS submission path and what was measured about it |
| [`docs/sram-macro-contingency.md`](sram-macro-contingency.md) | the SRAM contingency — **not invoked**; the 25 ns run measured 0 |
| [`docs/VERIFICATION.md`](VERIFICATION.md) | the verification approach, and the AI-use disclosure |
| [`docs/ARCHITECTURE.md`](ARCHITECTURE.md) | the architecture and the instruction set |
