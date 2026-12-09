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
| the side-set mask reaches bit 14 | one bit per pin for fifteen pins; a narrower mask silently drives the wrong pin |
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

## What is not verified

Stated plainly, because a write-up that overclaims is worse than one
that does not:

- **There is no formal verification.** The engine is small enough that
  a property like "the program counter never leaves the instruction
  memory" could be proved with a SAT solver, and it should be. It is
  not, yet.
- **There is no gate-level simulation.** The Tiny Tapeout flow
  recommends it, and it would catch the timing bugs that RTL
  simulation cannot. The design has not been through it.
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

2. **The side-set mask was too narrow.** Six bits against fifteen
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
