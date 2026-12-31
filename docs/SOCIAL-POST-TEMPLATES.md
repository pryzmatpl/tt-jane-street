# Social post templates — Jane Street protocol-emulator ASIC

**Post series:** chapter 3 of the Jane Street saga
**Source post:** `https://pryzm.at/insights/jane-street-chip-the-last-gate`
**Repository:** `github.com/pryzmatpl/tt-jane-street`
**Date prepared:** 2026-12-31
**Deadline the post supports:** 2027-01-19 11:59 UTC

---

## ⚠ Read this before publishing

**One gate is still open, and these posts say so.** The FPGA property
test currently fails: both programs read a duty cycle of 0.000, because
every chip register reads zero. The cause is diagnosed (a floating
active-low reset on PL_KEY1 with no pull-up) and a pull-up has been
added, but **the rebuild has not been re-measured yet**.

The templates below are written to that reality. Do not publish any
variant that claims the FPGA proof passes. If the rebuild lands and the
duty cycles differ, §6 below gives the exact edits to make.

**Also check the numbers before publishing.** This repository's numbers
move as the artefact is re-derived. The values below were current on
2026-12-31 and are traceable to a file each — the "where each number
comes from" table is the authority, not this document.

---

## 1. Where each number comes from

Copy this table when a reviewer asks. Every number has a file behind it.

| number | value | source |
|---|---|---|
| shipped GDS digest | `525efc68f0c0a3b6b740d95ec53ddc246f47d3e72e6587d23c6d34084b4c2bd3` | `submission/SHA256SUMS` |
| setup violations (slow corner) | 0 | `release/tt_um_jane_street/metrics.json` |
| hold violations | 0 | same |
| worst setup slack | +8.6827 ns | same |
| fmax (slow corner) | 61.2847 MHz | same |
| route DRC errors | 0 | same |
| antenna violating nets | 0 | same |
| lint errors / warnings | 0 / 16 | same |
| precheck | `PRECHECK_RC=0` | `docs/precheck-25ns-transcript.txt` |
| precheck CI job | `163897832319` | CI run `52936778361`, job `precheck` |
| published artefact | id `18318371470`, zip `sha256:35ba1f72…` | same CI run |
| closure gate | `closed`, 11/11, stale=false | `scripts/tt-jane-street-closure.mjs` |
| assembler tests | 21/21 | `test/run_tests.py` |
| gate-level simulation | 5/5 cocotb PASS | CI run `52328241456`, job `gl_test` |
| bitstream | `jane.fasm` 14.8 MB, `jane.bit` 2.0 MB | `fpga/build/route11/` |
| FPGA timing | 51.35 MHz vs a 50 MHz constraint | `fpga/build/route11/report.json` |
| FPGA property test | **FAIL — both duty cycles 0.000** | `docs/fpga-validation/README.md` |
| board | ALINX AX7010, Zynq-7000 `xc7z010clg400-1` | `fpga/README.md` |
| deadline | 2027-01-19 11:59 UTC (11:59pm AoE, 18 Jan) | Jane Street competition FAQ |

---

## 2. X / Twitter — single post

**Character budget:** 280. The copy below is **273**.

```
The last gate on our Jane Street chip was a floating reset pin.

19/20 gates closed. The 20th: prove two programs give two waveforms, on a board.

Not the RTL — a pushbutton pin with no pull-up, holding every register at 0.

pryzm.at/insights/jane-street-chip-the-last-gate
```

**Post it with:**

```bash
cd /home/node/.jaisiu/workspace/jaisiu/packages/nanoinstall/post-x
./post-x.mjs "$(cat /path/to/x-post-1.txt)"
```

---

## 3. X / Twitter — thread (5 posts)

Post in order. `post-x.mjs` does not thread by itself — post each
line, and reply each subsequent one to the previous tweet's id:

```bash
cd /home/node/.jaisiu/workspace/jaisiu/packages/nanoinstall/post-x
./post-x.mjs "$(cat x-1.txt)"
# then for each next post, use the id of the tweet it answers:
./reply_tweet.mjs <TWEET_ID_OF_PREVIOUS> "$(cat x-2.txt)"
```

### 1/5 — the hook

```
Our Jane Street protocol-emulator ASIC was down to one open gate:
prove on a board that two programs give two different waveforms.

The protocol lives in the program, not the silicon. The chip MUST change
its output when the program changes — or it's a hardwired protocol.
```

### 2/5 — the scoreboard

```
Nineteen of twenty gates are measurements with artefacts behind them:

· timing: 0 setup, 0 hold, +8.68 ns, 61.28 MHz
· precheck: PRECHECK_RC=0 on the exact bytes we ship
· closure gate: closed, 11/11
· gate-level sim: 5/5 · assembler: 21/21

The 20th was the FPGA. It failed.
```

### 3/5 — the failure

```
The bitstream loaded. The board was detected. Both programs assembled
and differed only in their delay field.

Then: both duty cycles came back 0.000. Every register read zero —
even one we had written a command earlier.

The JTAG TAP? Working perfectly.
```

### 4/5 — the cause

```
rst_n is on PL_KEY1 — a pushbutton — with no pull-up.

Active-low reset, floating pin ⇒ the chip sits in reset forever.
Every register reads zero. The TAP is separate silicon, so it doesn't
care.

One missing line of a constraint file. Not one line of RTL.
```

### 5/5 — the point, and the link

```
Two of three bugs in the last stretch were not in the chip:
a flag set in a shell history, and a floating reset pin.

The silicon was fine early. Everything around it wasn't.

pryzm.at/insights/jane-street-chip-the-last-gate
github.com/pryzmatpl/tt-jane-street
```

**Optional image:** the die cover is at
`jaisiu/packages/pryzm.at/frontend/public/assets/blog/jspe2-cover.png`.
Post with `--image`:

```bash
./post-x.mjs --image /path/to/jspe2-cover.png "$(cat x-1.txt)"
```

---

## 4. LinkedIn — company page post

**Budget:** 3 000 characters (LinkedIn's company-page limit). The copy
below is **2 367** (2 318 with the line breaks stripped).

**Post it with:**

```bash
cd /home/node/.jaisiu/workspace/jaisiu/packages/nanoinstall/post-linkedin
./post-linkedin.mjs "$(cat linkedin-post.txt)"
```

```
The last gate on our Jane Street chip was a floating reset pin.

We are building a programmable protocol-emulator ASIC for the Jane
Street competition. The idea: no UART, no SPI, no I2C controller in the
silicon. Four tiny engines read a program one instruction per clock and
drive the pins. Load a different program after fabrication and the chip
speaks a protocol nobody predicted.

That claim is falsifiable, so we test it: two programs, two waveforms.
Same side-set, same loop, same pin — only the delay field differs. If
the chip produced the same waveform for both, the whole design would be
worthless.

Nineteen of twenty gates are measurements with artefacts behind them:

· Timing: 0 setup violations, 0 hold, +8.68 ns slack, 61.28 MHz
· Precheck: PRECHECK_RC=0 on the exact GDS digest we submit
· Closure gate: closed, 11 of 11
· Gate-level simulation: 5/5 · assembler tests: 21/21

The twentieth gate is the FPGA proof. It is the one that puts the
central claim on real hardware, on an ALINX AX7010 over JTAG.

It failed. The bitstream loaded fine, the board was detected fine, both
programs assembled and differed only in their delay field. And then both
duty cycles came back 0.000 — every register read zero, including one we
had written a command earlier. Meanwhile the JTAG TAP on the same board
was working perfectly.

The cause was not in the chip. rst_n sits on PL_KEY1, a pushbutton, with
no pull-up. Active-low reset, floating pin — so the chip sat in reset
forever, which is exactly why every register read zero while the TAP,
being separate silicon, did not care. One missing line of a constraint
file.

Two of the three defects in this last stretch were not in the chip: a
router flag set that lived in a shell history instead of in the build
script, and that reset pin. Not one was in the RTL.

The rule we keep coming back to: a number with no artefact behind it is
not a result. If a check did not run, it is not_run, not pass. That is
why this post carries a failing test in it — a write-up that reports a
plausible success as a real one is worse than one that reports nothing.

The deadline is 18 January 2027. Nineteen gates are closed. The
twentieth is named, open, and diagnosed.

Full write-up: https://pryzm.at/insights/jane-street-chip-the-last-gate
Repository (Apache-2.0): https://github.com/pryzmatpl/tt-jane-street
```

---

## 5. One-paragraph version, for anything else

```
We are building a programmable protocol-emulator ASIC for the Jane
Street competition, where the protocol lives in the program rather than
in the silicon. Nineteen of twenty verification gates are now
measurements with artefacts behind them — timing closed at 61.28 MHz
with zero setup and hold violations, the official precheck passing on
the exact GDS digest we submit, and an independent closure gate
reporting 11 of 11. The twentieth gate, the on-board FPGA proof, is
still open: it failed because the active-low reset sits on a pushbutton
pin with no pull-up, so the chip floated in reset while the JTAG TAP
kept working. One missing line of a constraint file, and a lesson we
have now learned twice: a number with no artefact behind it is not a
result. pryzm.at/insights/jane-street-chip-the-last-gate
```

---

## 6. If the FPGA rebuild passes

The pull-up fix is in `fpga/synth/jane.xdc` and the design is being
rebuilt. **Only when the two duty cycles actually differ** should the
following be changed — and only then:

| template | change |
|---|---|
| X thread 3/5 | "Then: both duty cycles came back 0.000." → "Then: program A read 0.700 and program B read 0.300 — a difference of 0.400 against a threshold of 0.20." |
| X thread 4/5 | rewrite: the cause is now the *fix*, not the story |
| X thread 5/5 | "Two of three bugs…" → "Twenty of twenty gates." |
| LinkedIn | the whole second half: replace the failure narrative with the PASS and the measured duty cycles |
| §1 table | `FPGA property test` → `PASS — 0.700 vs 0.300, threshold 0.20` |

**The copy in these templates deliberately does not pre-announce that
outcome.** It says the gate is open because the gate is open. That
sentence has to be edited, not deleted — the story is that we report the
failure, not that we quietly drop it.

---

## 7. Checklist before publishing

- [ ] Re-read `docs/submission-readiness-2027-01-18.md` §2 — the gate table
- [ ] Re-read `tools/reconcile-state.jsonl`'s last line — `closure_verdict`
- [ ] Confirm the shipped digest in `submission/SHA256SUMS` still matches
- [ ] Confirm `docs/precheck-25ns-transcript.txt` still carries `PRECHECK_RC=0` **and** the shipped digest
- [ ] Confirm the FPGA property-test state in `docs/fpga-validation/README.md`
- [ ] Confirm the build succeeded (`cd tt-jane-street && pnpm test` or `python3 test/run_tests.py`)
- [ ] Decide whether to publish the failure narrative (§6) or the PASS narrative
- [ ] Link to the live post: `https://pryzm.at/insights/jane-street-chip-the-last-gate`
- [ ] Keep the repository link — the public repo is the evidence
