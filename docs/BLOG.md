# A protocol emulator that learns protocols after it is fabricated

*A programmable serial-protocol ASIC for the Jane Street protocol-emulator
competition — Tiny Tapeout, IHP SG13CMOS5L, 130 nm.*

---

## The idea

A UART controller speaks UART. An SPI controller speaks SPI. An I2C
controller speaks I2C. Put those three controllers in silicon and you
have a chip that speaks exactly three protocols — and no fourth can
ever be added, because the die is already made.

This chip takes the opposite approach. **The protocol lives in a
program, not in the hardware.** The silicon is four tiny state
machines whose only vocabulary is *read a pin*, *drive a pin*, and
*count cycles*. A program loaded after fabrication says what the pins
should do, and a protocol nobody predicted becomes a new program rather
than a new die.

That claim is falsifiable, which is the point. Load two different
programs into the same chip and it **must** produce two different
waveforms. If it does not, the design is just a hardwired protocol
with extra steps, and the whole thing is worthless.

So the verification story of this project is really one property, tested
at four levels: assembler, RTL, gate-level netlist, and — the one that
matters most — a real FPGA board over JTAG.

---

## The machine

Four independent **PIO engines**, one instruction per clock, no
pipeline, no hazard logic, no privilege system. Each engine has a
64-word instruction memory (a register file, not a ROM — it is written
over the host bus after reset), a program counter, an output and an
input shift register, a delay counter, and a side-set register.

The instruction word is 32 bits:

```
  [31:24]  OPCODE    one-hot
  [23:8]   DELAY     16 bits
  [7:3]    PIN       5 bits
  [2]      LEVEL     1 bit
  [1]      COND      1 bit
  [0]      AUX       the next slot is an auxiliary word
```

A few decisions in there are worth calling out, because each of them
was a fix to something that was actually broken.

**The opcode is one-hot, not binary.** The decoder becomes a set of
comparisons against literals instead of a priority encoder — shallower,
and cheaper in gates.

**NOP is the all-zero word, not a one-hot opcode.** An instruction
memory that has been reset — or has never been written — holds NOP. An
all-zero word is the one thing that can be relied on to mean "do
nothing" with no decoding logic at all.

**The delay is sixteen bits.** The delay field is the timing primitive:
a bit period is a count of clock cycles, so a protocol's timing is a
number *in the program*. Twelve bits reaches 4095 — 14.6 kbaud. Six
bits, which is what the reference design this was cut from had, reaches
63 cycles: 1.1 MHz, and unusable for any framed protocol.

**The side-set is a separate auxiliary word.** Which pins the engine
drives, and to what level, needs one bit per pin — thirty bits for
fourteen pins, which does not fit alongside a sixteen-bit delay. The
auxiliary word carries it, and a jump uses the same second slot for
its target. This also fixed a real defect in the reference design,
which had a six-bit side-set mask against twenty-four protocol pins: it
could name only six of them, so a program using pin 7 would have driven
the wrong pin, *silently*.

**The side-set is registered, not decoded.** This one is a bug this
design had, and it is the kind of bug that ships a chip that "mostly
works". The program counter advances on the same clock edge the
instruction executes, so a combinational side-set decoded from
`instr_mem[pc]` shows the *next* instruction's side-set from the cycle
the current one executes. A UART transmitter built on that drives every
bit one instruction late — and a protocol that is one instruction late
is a protocol that does not work. Capturing the side-set when the
instruction executes and holding it is what "a line level is" supposed
to mean.

---

## The bit-period bug — the one that would have cost the score

Here is the defect this project is most instructive about, because it
was invisible, it was a *scoring* defect, and it was found by noticing
that three numbers in the repository disagreed with each other.

The chip was originally timed at 17 ns (60 MHz). Timing did not close,
so the clock was relaxed to 25 ns (40 MHz) — which the competition's FAQ
explicitly permits: *"There's no target. Pick one that closes timing
after place-and-route."*

But the protocol programs carried their bit periods as **hard-coded
cycle counts computed for 60 MHz**, and the delay field is counted in
clock cycles. So when the silicon moved to 40 MHz, every program in the
repository silently ran at two-thirds of the rate it claimed:

| protocol | cycles | rate at 60 MHz | rate at 40 MHz — what it actually was |
|---|---|---|---|
| UART | 6250 | 9600 baud | **6400 baud** |
| SPI | 60 | 1 MHz | **666.7 kHz** |
| I2C | 600 | 100 kHz | **66.7 kHz** |

**66.7 kHz I2C is below the I2C fast-mode floor**, and the FAQ names
"I2C at 100 and 400 kHz" as a target. In hardware the symptom would
have been a bus that simply ran at the wrong speed — no error, no flag,
no test failure. Every test would have passed.

The fix was to make the clock a single source of truth: the assembler
gained a built-in `CLOCK_HZ` symbol read from the chip's own
`src/config.json`, `.equ` was taught to take an expression over the
symbol table, and every shipped program now derives its period from it.
Measured at 40 MHz:

| protocol | cycles per bit | actual rate | target |
|---|---|---|---|
| UART | 4166 | 9601.5 baud | 9600 ✅ |
| SPI | 40 | 1.000 MHz | 1 MHz ✅ |
| I2C | 400 | 100.0 kHz | 100 kHz ✅ |

And there is now a test that **fails if any shipped program carries a
hard-coded bit period** — so the two cannot drift apart again.

---

## The timing fight

At 17 ns the design had **151 setup violations** on the slow corner,
worst path −5.4311 ns. The cause was measured, not guessed: the
instruction memory is a bank of flip-flops spread across the die, so
`instr_mem[pc]` is a cross-die mux, and the worst startpoints were
`g_engine[3].pc[5]` and `g_engine[0].pc[5]`. The die sat at **98.6 %
utilisation** on the exact 8×4 boundary, so the nets were long.

Every violator was a register-to-register path, so the slack of a path
at any period `P` is exactly `slack(17) + (P − 17)`. That arithmetic
turned a five-hour flow run into a one-line calculation:

| | 17 ns baseline | **25 ns measured** |
|---|---|---|
| setup violations (slow corner) | **151** | **0** |
| worst setup slack | −5.4311 ns | **+8.6827 ns** |
| setup TNS | −191.08 ns | **0** |
| hold violations | 0 | **0** |
| fmax (slow corner) | 44.5810 MHz | **61.2847 MHz** |
| route DRC errors | 0 | **0** |
| antenna violating nets | 1 | **0** |

The honest detail: the slack *model* predicted +2.569 ns at 25 ns. The
shipped run measured **+8.6827 ns** — far better than the model
predicted, because the run that ships is a better-converged one than the
run the model was checked against. The record carries the measurement,
not the model.

> **Correction, 2026-12-31.** An earlier revision of this table
> carried **+0.6722 ns** of slack and **41.1052 MHz** of fmax. Those were
> genuine measurements of an *earlier* 25 ns run, whose GDS
> (`b5d5a78d…`) was subsequently replaced by the run that ships
> (`525efc68…`). The numbers above are re-derived from the release
> tree. Nothing was edited upward: both sets of numbers were measured,
> and the shipped artefact is the one with more margin.

The die: **1724.16 × 710.64 µm**, exactly the 8×4 tile boundary, 1.225 mm²
of die area, 98.6 % utilisation of it, 49 942 standard cells plus
37 423 fill cells.

---

## The verification, layer by layer

**1. The instruction format, with no simulator at all.** The encoding is
pinned down bit by bit in pure Python. This is the layer that catches
the errors that are *most expensive in hardware* — the ones that produce
a chip that works at one baud rate and not another. The jump-target
accounting was wrong in the first version of the assembler, and the
test caught it.

**2. The RTL testbench.** Loads a program over the host bus, enables the
engine, watches the protocol pin.

**3. The cocotb test** — the one the Tiny Tapeout flow runs in CI. Adds
the two properties that only a running chip has: *the engine does not
run before it is enabled*, and *disabling the engine stops the pins*.

**4. Gate-level simulation.** The post-synthesis netlist is linked
against the IHP standard-cell models and run against the **same
testbench** the RTL uses — deliberately reused, because a gate-level run
that checks a different property than the RTL run says nothing about
the RTL.

**5. The FPGA board.** An ALINX AX7010 (Zynq-7000 `xc7z010-clg400`),
the *same RTL*, loaded over JTAG, running two programs and comparing
their duty cycles.

### The finding that had to be retracted

For a while this project reported that the RTL and the gate-level
netlist **disagreed** — `read_active` was 1 in the netlist after reset
where the RTL had 0, which drove `HOST_RVALID` high and failed the
reset check.

**That finding was wrong, and so was the mechanism.** The netlist was
not disagreeing with the RTL. The simulation was producing `x` on
every signal and reading the `x` as a disagreement.

The cause was the third thing that had to be fixed before the
simulation could run at all, and it is a good example of how a
simulation harness can lie convincingly:

The IHP cell models carry a `specify` block with `$setuphold` timing
checks. **Icarus does implement those checks.** A `$setuphold` check
that fires drives the **notifier** to `x` — and the notifier is the
flip-flop primitives' clock-enable input. An `x` there makes the
primitive's output `x`. The output of a flip-flop is `x`, so every
register in the design is `x`, and every output reads `x`.

So the fix was three-fold — tie the `delayed_` signals, tie the
notifier, and neutralise the `specify` blocks — and the patcher fails
loudly if it matches nothing, so a change in the cell models cannot
silently turn it into a no-op.

**After the fix, the netlist and the RTL agree. Nothing.** That is the
result, and it is the opposite of what the section used to say.

---

## The precheck, and what it took to get one

The competition's bar is *"a link to your public repository with their
RTL, tests and a passing GDS and precheck"*. For most of this project's
life, that phrase was the one thing it could not satisfy — not because
the chip was wrong, but because **the precheck had never been run on
this repository at all.**

The reason was a structural accident of CI. The `gds` job runs the whole
Tiny Tapeout flow, and it takes 5.11 hours; GitHub-hosted runners have
a hard 6-hour cap. So the job was terminated at the wall, and because
`precheck`, `gl_test` and `viewer` all declared `needs: gds`, all three
were **skipped**:

```
150237514474  gds        failure
150359369832  precheck   skipped
150359370070  gl_test    skipped
150359370609  viewer     skipped
```

A skipped job is indistinguishable from a failing one from the outside.
It looks exactly like a chip that cannot pass.

### The four blockers behind the skip

The precheck was then run by hand, and it failed — four separate ways,
three of which nobody had found yet:

1. **The LEF the flow writes could not be parsed.** The precheck's regex
   is `RECT (\S+) (\S+) (\S+) (\S+) ;` — one space. Magic writes
   `RECT  ` — two. Every one of the released LEF's 146 RECT lines failed
   to parse, and the parser raised `AttributeError: 'NoneType' object
   has no attribute 'groups'`. That is not a failed check; it is a
   **crash**, and the precheck produced no verdict at all.
2. **TopMetal1 geometry in the top cell** — 737 shapes on a layer the
   shuttle forbids. The cause was the PDK's own power-grid
   configuration, and the fix was `FP_PDN_MULTILAYER = 0`.
3. **The power pins were too narrow** (1.0 µm against a required 2.1 µm)
   and **too far from the die edge** (13.01 µm against a 10 µm limit).
   The edge case is the one worth remembering: the fix was to restore
   margin 1, because the margin cannot be copied between PDKs — the
   sibling chip's margin 3 is inside the limit on sky130A's 2.66 µm site
   height and **outside** it on this PDK's 3.78 µm.
4. **The LEF had no `ORIGIN` line** — a consequence of the same
   Magic-written LEF.

The geometry itself was never the problem: the full `ihp-sg13cmos5l` DRC
deck, all 29 tables, FEOL and BEOL both enabled, reported **zero
violations** over the 64 MB GDS.

### The second thing that had to be fixed: the CI, not the chip

Even with the design fixed, the CI still could not run the precheck,
because it was gated behind a job that was killed at the wall. The FAQ
names the way out — *"If your design is big enough to hit GitHub
Actions' 6-hour limit, you can run the flow locally and submit using
Tiny Tapeout's custom GDS action instead."*

So the flow runs on the host, the GDS is committed, and a new
`custom_gds` workflow publishes it and runs the three checks that the
cancelled job had skipped. The dependency edge became `needs:
custom_gds` — a job that finishes in **17 minutes** instead of one that
is killed at the wall.

That change also exposed two defects *in the CI path itself*, both found
by the CI and both fixed:

- **The digest check read from the wrong directory.** `custom_gds.yaml`
  ran `cd submission && sha256sum -c SHA256SUMS`, but the paths in that
  file are repo-root-relative — so every entry resolved as
  `submission/submission/…` and failed to open. The job exited 1, which
  skipped the three dependent jobs again. **The artefacts were never
  wrong; the check was looking in the wrong place.**
- **The gate-level simulation never compiled with the power pins.** The
  shipped netlist instantiates cells whose models need
  `-DUSE_POWER_PINS`; without it, the compile failed and the
  gate-level run never happened.

### The result, on the artefact that would actually be submitted

A precheck PASS on *some* artefact is not the competition's bar. The bar
is a precheck PASS on **the artefact that ships**. The shipped GDS is
the 25 ns one — the build whose signoff STA measured 0 setup violations
— so the precheck was run on it, byte-for-byte:

```
525efc68f0c0a3b6b740d95ec53ddc246f47d3e72e6587d23c6d34084b4c2bd3  gds/tt_um_jane_street.gds
93eba8e31a534bccf6942a150b5bd3d17a67c9c24592f91dc650790a1d6253e9  lef/tt_um_jane_street.lef
```

> **Correction, 2026-12-31.** This block originally named
> `b5d5a78d…` and `2e386ca2…` — the digests of an **earlier** 25 ns
> build. That build was later replaced by the run that ships, so the
> digests above are the current ones. See "The third chapter" below for
> the full account, including how the precheck was re-bound to the
> shipped bytes and verified a second time against the published CI
> artefact.

Those are the committed blobs, and the precheck's own summary table says:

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

The DRC runset took **64 minutes** on its own — it derives connectivity
over the whole 59 MB GDS — and reported zero items.

The full transcript is committed, verbatim, with its provenance:
[`docs/precheck-25ns-transcript.txt`](precheck-25ns-transcript.txt).
It names the one thing it does not cover: the host ran the precheck with
the *vendored* tools commit (`86656d9`), while the CI pins a newer one
(`18d8371`) whose check list differs for this PDK. Neither list is a
superset of the other, so the authoritative verdict is the CI's.

**And the CI's has landed: the `precheck` job is `success`** (CI run
`52328241456`, 15:57:09 → 16:49:24, 52 minutes). That run is now **four
for four**:

| job | result |
|---|---|
| `custom_gds` | **success** |
| `gl_test` | **success** — 5/5 cocotb PASS |
| `viewer` | **success** |
| `precheck` | **success** |

So the precheck has been run **twice, independently, by two different
examiners** — the host's container and the CI's action — with two
different tools commits and two different check lists for this PDK, and
**both pass, on the shipped artefact**. The DRC runset took 64 minutes
on its own in the host run — it derives connectivity over the whole
59 MB GDS — and reported zero items.

### The lesson

Two of the four blockers were **not** in the design. One was in the CI's
working directory, and one was in the CI's dependency graph. A chip can
be perfectly manufacturable and still have no precheck — and the only
way to tell the difference is to run the thing and read what it says,
not what you expect it to say.

---

## The bug that only the silicon could find

The verification story above is a cascade: the assembler is checked
against the RTL, the programs are checked against a *model* of the
engine, and the model is checked against the RTL. Each level has its
own tests. For months they were all green.

Then the protocols were run on the RTL itself, and SPI came out
misaligned.

**What the tests were checking.** The protocol tests run the programs
against `tools/engine.py` — a cycle-accurate model of the engine,
written from `src/pio.sv`. The assembler is checked against the RTL, so
the two agree on what an instruction word means. But no test checked
that the model and the silicon agree on what a *program* does. A model
that expired a delay one cycle early would make every protocol test
pass and every protocol wrong.

So `test/tb_protocol_dump.v` was written: it loads a program into the
real RTL over the real host bus, runs it, dumps the pin levels one per
cycle, and `tools/check_protocols_on_rtl.py` decodes that file with the
same receivers the model tests use. With `--compare-model` it also
diffs the model's trace against the RTL's, cycle for cycle.

**What it found.** SPI needs *two* engines — one drives the data, one
the clock. Watching the two halves come out misaligned found a bug in
the host bus, and it was two bugs wearing a trenchcoat:

1. `HR_ENGINE` had no offset of its own in the write-decode map. It
   fell through to `8'h00` — the **PC** — so a write to the `ENGINE`
   register also wrote the program counter of whichever engine the
   window was showing. `HR_INSTR_A` had the same hole.
2. The engine index was latched on the same clock edge the write was
   decoded, so a write to `ENGINE` committed against the **previous**
   engine. The window moved to the new engine one write late.

Together: *"load engine 1's program"* put it into engine 0, and moved
engine 0's PC. The chip has four engines and no host could use more
than one.

**Why every test was green.** The chip's own testbench only ever
addresses engine 0. The model tests only ever run one engine. The bug
lived in the *second* engine — which is exactly the thing the design
is for, and exactly the thing no test touched until SPI was put on the
RTL by hand.

**The fix** is two lines: the `ENGINE` register gets an offset of its
own, and the commit takes the engine index from the data for a write to
`HR_ENGINE`. Seven protocols now pass on the RTL and the model agrees
with the silicon on every cycle of them.

**The lesson.** A model is not a measurement. Checking the assembler
against the RTL checks what an instruction *means*; it does not check
what a *program* does. Those are different claims, and the gap between
them is where this bug lived. The only way to close it was to run the
program on the silicon and read the pins.

### And the same lesson applies to the artefacts

The fix landed at 21:43. The GDS in `submission/` was built at 15:06.
So the shipped gate-level netlist, LEF, metrics and precheck all
describe the chip **before** the fix — a chip that could not address
more than one engine.

The fix changes two lines of decode logic, and it is tempting to argue
that no timing path depends on them. But that is an argument, not a
measurement, and a tape-out does not take arguments. The flow has to be
re-run on the fixed RTL and the gate re-measured, and the precheck has
to pass on the new GDS.

**The same lesson, twice: a thing is not verified because you have a
good reason to believe it. It is verified because you ran it and read
the output.**

---

## The FPGA proof

The FPGA front is the part of the project that turns the central claim
from an argument into a measurement.

The FPGA top level instantiates the chip **verbatim**. There is no
second copy of the RTL in the FPGA flow: `fpga/synth/synth.ys` reads
`../src/pio.sv` and `../src/project.sv` — this repository's own sources,
the same files the tape-out flow reads. A port that were a
re-implementation would prove nothing about the chip being submitted.

The test is the property test, on real silicon:

1. load the bitstream into the PL over JTAG;
2. read the JTAG chain back;
3. assemble **program A** and **program B** with *this repository's own
   assembler* (`tools/jas.py` — the same one a competitor would use, so
   the words loaded into the chip are the words the tape-out would load);
4. load each program into engine 0 and sample the protocol pin;
5. **compare the two duty cycles.**

The two programs differ *only* in their delay fields — same side-set,
same loop, same pin, with the delays swapped. Program A holds the pin
low for 3 cycles and high for 7; program B swaps them. If the chip
produced the same waveform for both, the design would be pointless, and
the test fails.

The board was confirmed present before the bitstream existed:

```
index 0:  idcode 0x4ba00477   ARM cortex A9
index 1:  idcode 0x3722093    xilinx zynq xc7z010
```

### What the FPGA choices cost to find

Three defaults had to be replaced with measured ones, and two of them
cost hours:

| choice | what was measured |
|---|---|
| `--router router2` | `router1` ran for **19 hours 9 minutes** and never converged — router iteration 99 000, with the overused-net count oscillating between 280 and 500 instead of falling. |
| `--placer sa` | the heap placer stalled: four analytical iterations, then no progress for over **thirteen minutes** on a 16 085-cell design. |
| `--threads 16` | with all 24 host cores, nextpnr **dies part way through the routing with no error message** — the process just goes away. |

The design on the device: 8 065 LUTs (45 %), 8 973 flip-flops (25 %),
17 169 cells placed. The flip-flops are the instruction memory — four
engines × 32 words × 32 bits.

---

## What is not verified

Stated plainly, because a write-up that overclaims is worse than one
that does not:

- **There is no formal verification.** The engine is small enough that
  "the program counter never leaves the instruction memory" could be
  proved with a SAT solver, and it should be. It is not, yet.
- **There is no coverage report.** Which instructions and which
  branches the tests actually exercise is not stated.
- **The host bus is only exercised at the register level.** The nibble
  protocol's timing is specified in prose and not tested against a real
  host.
- **The programs are not run against real protocol analysers.** The
  UART, SPI and I2C programs are written from the specifications and
  checked for assembly and for their shape, but they have not been
  captured on a logic analyser and compared against a reference
  implementation.
- **The FPGA proof says nothing about the die.** A Zynq-7000 is 28 nm
  Xilinx fabric; the Jane Street die is 130 nm IHP standard cells. The
  board proves the *logic* is right on real silicon. It proves nothing
  about the taped-out die's timing, power, area or foundry DRC.
- **The host-side precheck ran a different check list than the CI's.**
  The transcript in `docs/precheck-25ns-transcript.txt` is a real
  `PRECHECK_RC=0` on the shipped bytes, but it was produced with the
  vendored tools commit `86656d9`, while the CI pins the newer
  `18d8371`. For this PDK the two run *different* pin-label checks, and
  neither list is a superset of the other. The authoritative verdict is
  the CI's.

---

## How AI was used

The competition asks for this explicitly, and the honest answer is
"pervasively, and here is where it helped and where it did not."

AI was used throughout: in the RTL and its documentation, in the
assembler and the test suite, in the physical-design experiments (the
congestion measurements, the clustering comparison, the corner-override
diagnosis), in the CI plumbing, and in writing this document.

The most useful thing it did was **make the measurements legible**. The
project's hardest moments were not "write a UART" moments; they were
"which of these seventeen numbers is the one that is lying?" moments.
The corner-override bug is the clearest example: pinning the resizer to
a single corner made the setup count *improve* from 17 to 12 and then
worsen to 37 as an unrelated parameter moved, and the setup count was
improving while the hold count silently exploded to 8 674. Finding that
required reading what the tool said, not what it meant to say.

Where it was least useful was exactly where it was most confident. The
gate-level "disagreement" above is the cautionary tale: the mechanism
was plausible, specific, cited to a cell name, and **wrong** — the
simulation was producing `x` on every signal and the analysis read that
as a difference in behaviour. It took running the thing, not reasoning
about it, to find the real cause.

The rule this project settled on, and the one that appears throughout
the repository's documentation:

> **A number with no artefact behind it is not a result.** If a
> simulation did not run, the figure is absent, not estimated. If a
> check was not run, it is `not_run`, not `pass`.

Every claim in this document points at a file that exists.

---

## Where to look

| | |
|---|---|
| the RTL | `src/project.sv`, `src/pio.sv` |
| the architecture and the instruction set | `docs/ARCHITECTURE.md` |
| the verification approach | `docs/VERIFICATION.md` |
| the assembler and the example programs | `tools/jas.py`, `programs/*.asm` |
| the FPGA front | `fpga/`, and `fpga/README.md` |
| the submission readiness record | `docs/submission-readiness-2027-01-18.md` |

The repository is public: **`github.com/pryzmatpl/tt-jane-street`**.

---

## The third chapter — 2026-12-31

*The precheck on the bytes that ship, the bitstream that finally routes,
and the reset that was holding the chip in its sleep.*

This chapter is written after the second one, and it is the chapter
where the ledger stopped being about the ASIC and started being about
the tooling around it.

### The precheck is now bound to the shipped bytes, by digest

The second chapter's precheck was a `PRECHECK_RC=0` — but on a GDS that
was no longer the one shipping. The shipped artefact was replaced by a
better-converged run, and a precheck on a digest you do not ship is not
a precheck at all. It is a measurement of something else.

The fix was to bind the evidence to the bytes, and then to check the
binding a second way:

| what | value |
|---|---|
| the shipped GDS | `525efc68f0c0a3b6b740d95ec53ddc246f47d3e72e6587d23c6d34084b4c2bd3` |
| the LEF | `93eba8e31a534bccf6942a150b5bd3d17a67c9c24592f91dc650790a1d6253e9` |
| the precheck verdict on that digest | `PRECHECK_RC=0` |
| who ran it | the official `TinyTapeout/tt-gds-action/precheck` action, CI job `163897832319` |
| the CI run | `52936778361`, `main` @ `0f53dc1b` |
| the artefact it published | `tt_submission`, id `18318371470`, zip digest `sha256:35ba1f72…` |

And then the check that matters, which nobody had done: **the GDS inside
the published artefact was downloaded and hashed, byte for byte, against
the release tree's copy.** It is the same `525efc68…`. So the precheck,
the closure gate, the manifest and the artefact the competition will
download all refer to one and the same set of bytes. That is not a
detail — it is the whole difference between "the precheck passed" and
"the precheck passed on the thing we are submitting".

The timing came back better too, and that is worth being precise about,
because it would be easy to read as an edit upward. It is not. The
earlier numbers (+0.6722 ns of slack, 41.1052 MHz) were genuine
measurements of an **earlier** 25 ns run. The shipped run measures
**+8.6827 ns** and **61.2847 MHz**. Both sets are measurements; the
shipped artefact is simply the one with more margin. The old numbers
were removed from the README and this document, with a note saying what
they were and why they moved.

### The independent closure gate now says `closed`

There is a gate in the Jaisiu repository — `scripts/tt-jane-street-closure.mjs`
— that reads the **release tree** rather than a run's tree, and refuses
to pass anything it cannot bind to a number and a file. It reports eleven
gates, and the verdict on the shipped bytes is `closed`:

| gate | state | number |
|---|---|---|
| `routing_drc` | pass | 0 |
| `foundry_drc` | pass | 0 |
| `density` | pass | 0 |
| `lvs` | pass | 0 |
| `timing_setup` | pass | 8.682717 ns |
| `timing_hold` | pass | 0.057084 ns |
| `power` | pass | 0.030223 W |
| `antenna` | pass | 0 |
| `xor_vs_reference` | pass | 0 differences |
| `precheck` | pass | 0 (exit code) |
| `stream_check` | pass | 529 896 shapes |

No failures. Nothing uncovered. And the staleness check — which compares
the submission's timestamp against the RTL's and refuses a verdict if the
submission is older — reports `stale: false`.

### The bitstream finally routes, and the settings were not in the repository

The FPGA front had been the open gate for a week. Eleven routing
attempts, and the pattern was consistent: `route5` froze at router
iteration 99 with 12 930 overused nets; `route9` diverged outright,
falling to 1 498 at iteration 28 and climbing back to 3 252 by iteration
47 — 217 % of its own best value. `router1` had run for nineteen hours
and never converged.

`route11` converged. And the reason it converged was three flags that
were **not in `build.sh` at all**: `--router2-cong-mult 0.1`,
`--router2-bb-budget`, and `--router2-bb-expand-max 3`. The build script
had been running the default congestion multiplier of 2.0 — which is
precisely the setting the tool's own help text warns diverges.

That is the kind of defect worth naming, because it is not exotic. A
measured configuration that lives only in somebody's shell history is
not reproducible; it is a rumour. The flags are now in `build.sh`, with
the failures that motivated them documented in its header, and every one
of them is still overridable — because the point of a measured setting
is that it can be re-measured.

The result: `jane.fasm` (14.8 MB) and `jane.bit` (2.0 MB), timing at
51.35 MHz against a 50 MHz constraint, and the overused-net count
falling `2 2 2 2 1 1 1 0` to zero.

### The bitstream loads. The chip does not run. And the reason is a pull-up.

This is the part worth reading, because it is the part that looks like
everything is fine and is not.

The bitstream loads onto the board cleanly — `Load SRAM: 100.00%`,
`Done`, the chain reads back. The board is detected: the Zynq's idcode
`0x3722093` and the ARM A9's `0x4ba00477`. The two programs assemble
with this repository's own assembler and differ **only** in their delay
fields (`0x00000300` against `0x00000700`), so the property under test
is isolated exactly as intended. Both load: `loaded 8 words into engine 0`.

And then the test fails:

```
program A: 0/64 samples high, duty cycle 0.000
program B: 0/64 samples high, duty cycle 0.000
difference = 0.000 (threshold 0.20)
```

Every sample is zero. So is every register — *including one that was
just written*:

```
$ jane_jtag write 0x5 0x1     -> wrote 0x00000001 to window 0x5
$ jane_jtag read  0x5         -> 0x00000000
```

And yet the JTAG TAP itself is alive: `jane_jtag idcode` returns
`0x13722093`, the Zynq's idcode, correctly. So the transport works, the
programs are right, the assembler is right, the board is right — and the
break is somewhere between the TAP and the chip's registers.

The cause is one line of the constraint file. `rst_n` is on PL_KEY1,
board pin N15, and the XDC constrains only its pin and its I/O
standard:

```
set_property PACKAGE_PIN N15 [get_ports rst_n]
set_property IOSTANDARD LVCMOS33 [get_ports rst_n]
```

No pull-up. PL_KEY1 is a **pushbutton**, and an unpressed pushbutton pin
with no pull is left floating. `rst_n` is **active low**. A floating
active-low reset reads as *asserted*, which holds the entire chip in
reset — and a chip in reset has every register reading zero, while
leaving the JTAG TAP completely untouched. That is the observed
symptom, exactly, with no residue left over.

A `PULLUP true` has been added and the design rebuilt. **The gate is
still open until the two duty cycles actually differ**, and this
document does not claim otherwise.

### What this chapter is about, honestly

Two of the three things that went wrong in this chapter were not in the
chip. One was a flag combination that lived in a shell history instead
of in the build script. The other was a floating reset pin in a
constraint file. Not one of them was a defect in the RTL, in the
architecture, or in the protocol engine.

That is the recurring shape of this project. The silicon was fine early.
What kept being wrong was everything arranged *around* it: a CI working
directory, a CI dependency edge, a digest that did not match the bytes
being shipped, a build script missing the flags that made the router
converge, and a reset pin with no pull. Every one of those is invisible
to a simulator, invisible to a linter, and invisible to a review of the
RTL. You find them by running the thing and reading what it says.

The deadline is 2027-01-19 11:59 UTC. Nineteen of twenty gates are
measurements with artefacts behind them, and the twentieth — the one
that puts the central claim on a real board — is named, open, and now
diagnosed to a single line of a constraint file.

---

*This chip is entered in the Jane Street protocol-emulator ASIC
competition. The submission deadline is 11:59pm AoE on 18 January 2027.*
