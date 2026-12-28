# The verification approach

## What has to be verified

A protocol emulator has one property that matters more than all the
others:

> After the die is fabricated, a **different program** must produce a
> **different wire waveform**.

Everything else — the instruction format, the delay's accuracy, the
reset behaviour — is in service of that. If the chip ran a fixed UART
regardless of what was loaded into it, the whole design would be
pointless, and no amount of testing the UART itself would catch it.

So the verification is built around that property.

## The layers

### 1. The instruction format (no simulator)

`test/run_tests.py` pins down the encoding of the instruction word,
bit by bit, and runs with nothing but the Python standard library.

This is the layer that catches the errors that are **most expensive** in
hardware, because they are the ones that produce a chip that works at
one baud rate and not another:

| What is checked | Why it matters |
|---|---|
| the delay field reaches 6250 | 9600 baud at 60 MHz needs 6250 cycles per bit; a narrower field cannot express a UART bit period |
| the side-set mask reaches bit 14 | one bit per pin for fourteen pins; a narrower mask silently drives the wrong pin |
| the side-set value reaches bit 14 | the same, for the level |
| the opcode is one-hot | the decoder is literal comparisons, not a priority encoder |
| the opcodes do not collide | two operations sharing an opcode would be a silent misdecode |
| a jump target accounts for the slots the jumps themselves take | a jump's own target word shifts everything after it; a naive assembler jumps into the middle of the previous jump's data |
| every example program assembles and fits in 64 words | an example that does not assemble is a broken example |

That last group is not hypothetical. The jump-target accounting was
wrong in the first version of the assembler, and the test caught it.

These tests need no simulator, so they run in the Tiny Tapeout CI, in
a container, on a laptop, anywhere.

### 2. The RTL testbench

`test/tb_jane_street.v` loads a program into the engine's instruction
memory over the host bus, enables the engine, and watches the protocol
pin.

It checks the reset state, that a program drives the pin, and that the
pin toggles between levels.

### 3. The cocotb test

`test/test.py` is the test the Tiny Tapeout flow runs in CI. It has
the same three checks, plus two more:

- **The engine does not run before it is enabled.** The host loads a
  program and *then* enables the engine. Between those two moments the
  engine must be idle — if it ran as soon as the program was loaded,
  the host would have no control over when the protocol starts.

- **Disabling the engine stops the pins.** The chip is deselected and
  powered down in the real system, so the engine has to be stoppable.

## The property test

The test that matters most loads **two different programs** and checks
that they produce **different waveforms**.

The two programs differ only in their delay fields — the same
side-set, the same loop, the same pin — with the two delays swapped.
Program A holds the pin low for 3 cycles and high for 7; program B
holds it low for 7 and high for 3.

If the chip produced the same waveform for both, it would be running a
hardwired protocol rather than a program, and the design's central
claim would be false. The test would fail.

This is the check that makes the design honest.

## The FPGA — the property test on real silicon

Everything above is simulation. The FPGA front is the same property
test, run on a **real board**: an ALINX AX7010 (Zynq-7000
`xc7z010-clg400`), driven over JTAG.

It is the layer that matters most, because it is the only one where
the answer comes from hardware rather than from a model of hardware.

### The RTL is the same RTL

`fpga/synth/synth.ys` reads `../src/pio.sv` and `../src/project.sv` —
**this repository's own sources**, the same files the Tiny Tapeout flow
reads and the same files the gate-level netlist was built from.

There is no second copy of the RTL in the FPGA flow. This is the whole
point: a port that were a re-implementation would prove nothing about
the chip being submitted, because it would be a different chip.

### What it does

1. loads the bitstream into the PL over JTAG;
2. reads the JTAG chain back, proving the board is there and the
   bitstream is loaded;
3. assembles **program A** and **program B** with **this repository's
   own assembler** (`tools/jas.py`) — so the words loaded into the chip
   are the words the tape-out would load, not a transcription;
4. loads each program into engine 0 and samples the protocol pin;
5. **compares the two duty cycles.**

The two programs differ only in their delay fields, exactly as in the
simulation property test. If the chip produced the same waveform for
both, the test fails.

### What it does NOT prove

Stated here as firmly as anywhere, because a board result invites
over-reading:

- A Zynq-7000 is **28 nm Xilinx FPGA fabric**. The Jane Street die is
  **130 nm IHP standard cells**. The board proves the **logic** is
  right on real silicon. It proves **nothing** about the taped-out
  die's timing, power, area or foundry DRC — those are measured on the
  real flow, and recorded in
  [`submission-readiness-2027-01-18.md`](submission-readiness-2027-01-18.md).
- The JTAG sampling rate is much slower than the chip's clock, so the
  samples are a **sparse** view of the waveform, not a scope capture.
  That is why the property tested is the duty cycle over many samples
  rather than an exact edge count.

The board was confirmed present over JTAG before any bitstream existed:

```
index 0:  idcode 0x4ba00477   ARM cortex A9
index 1:  idcode 0x3722093    xilinx zynq xc7z010
```

See [`fpga/README.md`](../fpga/README.md) for the flow and for the
measured router, placer and thread choices.

## What is not verified

Stated plainly, because a write-up that overclaims is worse than one
that does not:

- **There is no formal verification.** The engine is small enough that
  a property like "the program counter never leaves the instruction
  memory" could be proved with a SAT solver, and it should be. It is
  not, yet.
- **There is no coverage report.** A statement of which instructions
  and which branches the tests exercise would be better than nothing.
- **The host bus is only exercised at the register level.** The nibble
  protocol's timing — how long the host must hold each nibble, whether
  a back-to-back write works — is specified in prose and not tested
  against a real host.
- **The programs are not run against real protocol analysers.** The
  UART, SPI and I2C programs are written from the protocol
  specifications and checked for assembly and for their shape, but they
  have not been captured on a logic analyser and compared against a
  reference implementation.
- **The FPGA proof says nothing about the die.** It runs the RTL on
  28 nm FPGA fabric, not on the 130 nm standard-cell die. It is a
  check on the *logic*, not on the *layout*.

## Gate-level simulation

The Tiny Tapeout flow "strongly recommends" gate-level simulation, and
it is now done: the post-synthesis netlist is simulated, it passes, and
it agrees with the RTL.

It took three fixes to the cell models to get there, and the third
one is the interesting one -- it is what a finding that turned out to
be wrong was made of.

### What it does

`test/run_gate_level_sim.sh` links the **post-synthesis netlist** -- the
gate-level database the flow actually produced -- against the IHP
standard-cell models and their primitives, and runs the **same
testbench** the RTL test uses. The testbench is reused rather than
rewritten, deliberately: a gate-level run that checks a different
property than the RTL run says nothing about the RTL.

The netlist it ran is the released one,
`release/tt_um_jane_street/nl/tt_um_jane_street.nl.v` -- the flat netlist
that corresponds to the shipped GDS.

### Three things had to be fixed before it could run at all

Both are in the PDK's cell models, and the PDK is not modified: the
models are copied to a scratch directory and patched there, at compile
time, by `test/patch_cell_models_for_sim.py`.

1. **The `notifier` signal.** The cell models declare `reg notifier;` and
   feed it to the flip-flop primitives as their clock-enable input.
   Nothing drives it -- it was meant to come from the specify block's
   timing checks, which Icarus does not implement. An `x` there means
   the flip-flops never clock at all.
2. **The `delayed_` signals.** The models route every signal through a
   `delayed_` copy that the same timing checks are supposed to drive.
   Those copies are undriven wires, so they are `x`: an `x` on the
   delayed clock means no clock edge is ever seen, and an `x` on the
   delayed reset means the primitive's reset input is `x`.

Tying each `delayed_` signal to its undelayed source makes the
simulation a zero-delay one, which is what a run with no timing
annotation should be. The patcher fails loudly if it matches nothing,
so a change in the cell models cannot silently turn it into a no-op.

### What it found

**Nothing. The netlist and the RTL agree.**

That is the result, and it is the opposite of what this section used
to say.

### THE FINDING THAT WAS RETRACTED, AND WHY

From December 2026 until 2026-12-26 this repository reported:

**The RTL and the gate-level netlist disagree.**

With the same stimulus, the same reset sequence and the same reads:

| | `read_active` | `pio_rvalid` | `uo_out` |
|---|---|---|---|
| RTL | 0 | 0 | `00000000` |
| post-synthesis netlist | **1** | 0 | `00000010` |

`read_active` was 1 in the netlist after reset, which drove
`HOST_RVALID` (`uo_out[1]`) high and failed the reset check. A
mechanism was traced to the cell level, to a delay gate
(`sg13cmos5l_dlygate4sd3_1`) in the read path.

**That mechanism was wrong, and so was the finding.** The netlist was
not disagreeing with the RTL. The simulation was producing `x` on
every signal and reading the `x` as a disagreement.

The cause was the third thing that had to be fixed before the
simulation could run at all, and it is the same class of problem as
the first two:

3. **The `specify` blocks.** The cell models carry a `specify` block
   with timing checks:

       specify
           (posedge CLK => (Q+:D)) = 0;
           $setuphold (posedge CLK, posedge D, 0, 0, notifier,,, delayed_CLK, delayed_D);
           ...
       endspecify

   **Icarus does implement those timing checks.** A `$setuphold` check
   that fires drives the **notifier** to `x` -- and the notifier is
   the primitives' clock-enable input, so an `x` there makes the
   primitive's output `x`. The output of a flip-flop is `x`, so every
   register in the design is `x`, and every output reads `x`.

   So tying the `delayed_` signals and the notifier was **necessary but
   not sufficient**. The specify blocks were still there, still firing,
   and still poisoning the notifier.

It was measured with three probes rather than argued:

| probe | result |
|---|---|
| the bare UDP primitive, driven by hand | `q=1` after an edge |
| the model WITH its specify block, patched | `q=x` |
| the SAME model with the specify block removed | `q=1` after an edge |

The third probe is the same model rebuilt by hand with the specify
block omitted. That difference is the whole finding.

`test/patch_cell_models_for_sim.py` now removes the specify blocks as
well -- 84 of them -- and fails loudly if it stops matching.

### The result

    PASS  the chip resets to a known state
    PASS  program A drives the protocol pin
    PASS  program B drives the protocol pin
    PASS  the two programs produce DIFFERENT waveforms
    PASS  program A's waveform has edges
    PASS  program B's waveform has edges
    tb_jane_street: PASS
    === GATE-LEVEL SIM EXIT: 0 ===

**The post-synthesis netlist -- the thing that will actually be
fabricated -- computes the same function as the RTL, and a different
program produces a different waveform in the netlist too.** That is
the property that matters, and it is now measured rather than
suspected.

### The CI's own gate-level test

The Tiny Tapeout CI has a `gl_test` job, and it runs the cocotb
testbench against the gate-level netlist. It does this:

    cp tt_submission/*.v test/gate_level_netlist.v
    cd test
    make clean
    GATES=yes make

**The test Makefile had no `GATES` mode at all**, so that job would
have run the RTL simulation and reported it as a gate-level test --
worse than not running it, because the job would be green and mean
nothing.

The Makefile now understands `GATES=yes`, and it means three things:
the cell models are patched first, the gate-level netlist is linked
instead of the RTL, and the SAME testbench is used -- because a
gate-level run that checks a different property than the RTL run says
nothing about the RTL.

Against the post-synthesis netlist:

    test.test_reset_gives_a_known_state                        PASS
    test.test_a_program_drives_the_protocol_pin                PASS
    test.test_a_different_program_gives_a_different_waveform   PASS
    test.test_the_engine_does_not_run_before_it_is_enabled     PASS
    test.test_disabling_the_engine_stops_the_pins              PASS

    TESTS=5 PASS=5 FAIL=0 SKIP=0

So the competition's own definition of a protocol emulator -- that
someone can write a brand new program for the chip after it has been
made, and have it speak a protocol nobody planned for -- is checked
on the netlist that will be fabricated, and it holds.

The honest way to record a retracted finding is to say it was wrong,
say why, and say what was measured instead. A reader who only sees
the retraction would reasonably wonder whether the replacement result
is more trustworthy; the three probes above are the answer, because
they are a controlled comparison against the same model.

### The honest limit

This is a **functional** gate-level simulation. It checks that the
post-synthesis netlist computes the same function as the RTL. It does
**not** check timing: there are no delays and no SDF back-annotation.
For timing the flow's own STA is the authority, and it has run and
passed. What this simulation adds is the thing STA cannot see -- whether
the synthesised netlist is functionally the design.

## How AI was used

Jane Street asked entrants to describe how they used AI tools, so this
is a direct answer.

The design was developed with an AI coding assistant working in an
agentic loop: the assistant wrote the RTL, the assembler and the
tests, ran them, read the failures, and fixed the causes. The
substantive findings in this repository came out of that loop.

The three that mattered most were all found by a test failing rather
than by inspection:

1. **The delay field was too narrow.** The instruction format was
   inherited from a larger reference design with a six-bit delay. The
   assembler refused to encode 6250 — a UART bit period at 9600 baud —
   and that refusal is what exposed it. The fix was a sixteen-bit
   delay, which in turn forced the auxiliary-word design, because the
   side-set mask and value no longer fit alongside it.

2. **The side-set mask was too narrow.** Six bits against fourteen
   protocol pins. A program naming pin 7 would have driven the wrong
   pin, silently — the kind of bug that looks like a protocol bug and
   gets debugged as one.

3. **The jump-target accounting was wrong.** Each jump takes two
   slots, so every jump shifts the code after it. The first assembler
   resolved the targets before the layout was final, and the second
   version mutated the word map while iterating over it. The
   analytic-layout rewrite fixed it, and the test that pins it down is
   the one that caught the second version.

The pattern is worth stating: **the tests found the bugs, not the
review.** In each case the failure was a specific, mechanical
complaint — a value that would not fit, a mask that would not reach —
and each one pointed straight at the defect.

The test suite is written so that it can catch these without an LLM in
the loop. That is deliberate: the properties being checked are
arithmetic facts about the instruction format, and they should be
checkable by anyone, with or without an assistant.
