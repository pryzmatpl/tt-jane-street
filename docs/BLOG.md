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
| worst setup slack | −5.4311 ns | **+0.6722 ns** |
| setup TNS | −191.08 ns | **0** |
| hold violations | 0 | **0** |
| fmax (slow corner) | 44.5810 MHz | **41.1052 MHz** |
| route DRC errors | 0 | **0** |
| antenna violating nets | 1 | **0** |

The honest detail: the slack *model* predicted +2.569 ns at 25 ns and
the measurement returned **+0.672 ns**. The model over-predicted the
margin by 1.897 ns. The margin is real, and it survives — it is still
1.3× the resizer-versus-signoff-STA disagreement this project's own
docs measure — but only just, and the record carries the measurement,
not the model.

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
b5d5a78d859ae183fb20742ef43a358e7a453a5dd87787d53b6758e8ca4a19c3  gds/tt_um_jane_street.gds
2e386ca28a7b52149e506fcc38b8810acc75a0dfc3cb4929d4126c8e90062d7b  lef/tt_um_jane_street.lef
```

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

*This chip is entered in the Jane Street protocol-emulator ASIC
competition. The submission deadline is 11:59pm AoE on 18 January 2027.*
