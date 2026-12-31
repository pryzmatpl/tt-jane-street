# Jane Street Protocol Emulator

A programmable protocol-emulator ASIC for the
[Jane Street protocol emulator competition](https://tinytapeout.com/competitions/jane-street-tt-protocol-emulator/).

**The protocol lives in the program, not in the silicon.**

There is no UART, no SPI controller and no I2C controller in this chip.
There is a bank of small instruction-memory state machines that read a
program one instruction per clock and drive the pins directly. Load a
different program after the die is fabricated and the chip speaks a
protocol nobody predicted.

That is the whole idea, and it is what the competition asked for:

> The real test is whether someone can write a brand new program for
> your chip after it's been made and have it speak a protocol you never
> planned for.

## The chip

| | |
|---|---|
| Process | IHP 130 nm CMOS5L, via Tiny Tapeout |
| Tiles | 8x4 |
| Die | 1724 × 711 µm (1.225 mm²) |
| Top module | `tt_um_jane_street` |
| Protocol pins | 14 (4 bidirectional, 4 sampled, 6 driven) |
| Host pins | the remaining 9 (write strobe, address, data, ack) |
| Engines | 4, each with a 64-word instruction memory |
| Instructions | 9 operations, a 32-bit word |

The full description is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Tapeout status

### Where it stands now

The design is **timing-closed**. Measured from the **25 ns** run — the
one whose artefacts are shipped in `submission/` — and re-derived from
the release tree on 2026-12-31:

| check | measured | acceptance |
|---|---|---|
| **Setup violations, slow corner** | **0** | 0 ✅ |
| **Hold violations** | **0** | 0 ✅ |
| Worst setup slack (slow corner) | **+8.6827 ns** | ≥ 0 ✅ |
| Setup TNS (slow corner) | **0** | 0 ✅ |
| fmax (slow corner) | **61.2847 MHz** | ≥ 40 MHz (the 25 ns constraint) ✅ |
| Routing DRC | **0** | 0 ✅ |
| Lint errors | **0** | 0 ✅ |
| Power grid violations (VPWR / VGND) | **0 / 0** | 0 ✅ |
| Antenna violating nets | **0** | 0 ✅ |
| Disconnected pins (critical) | **0** | 0 ✅ |
| Die bbox | `1724.16 × 710.64 µm` | exactly the 8×4 boundary ✅ |
| KLayout SG13CMOS5L DRC (precheck) | **0 errors** | 0 ✅ |
| **Tiny Tapeout precheck** | **PASS on the shipped artefact** — `PRECHECK_RC=0` | ✅ |

The shipped GDS is `sha256 525efc68f0c0a3b6b740d95ec53ddc246f47d3e72e6587d23c6d34084b4c2bd3`.
That digest was verified a second time, independently: the CI's own
`tt_submission` artefact (id `18318371470`, zip digest
`sha256:35ba1f726284578f0c0ef59157cd4e79b1f41e76bb96049a9cd93e7a86a764c8`)
was downloaded and the GDS *inside* it hashed to the same value. So the
precheck is a statement about the bytes that ship, not about a build
that merely resembles them.

> **A note on the two timing figures.** An earlier revision of this
> table quoted **+0.6722 ns** of slack and **41.1052 MHz** of fmax. Those
> were real measurements — but from an *earlier* 25 ns run, whose GDS
> (`b5d5a78d…`) was later replaced. The numbers above are the ones
> re-derived from the release tree that actually ships. The margin grew
> because the run is a different, better-converged one, not because the
> claim was edited upward.

The clock is **25 ns (40 MHz)**. The Jane Street FAQ sets no target
frequency — *"There's no target. Pick one that closes timing after
place-and-route"* — and this design counts protocol bit periods in
clock cycles, so the period is a free variable. It was moved from 17 ns
to close the slow corner; the full reasoning, and the measurement that
closed the gate, are in
[docs/CLOCK-PERIOD-CONSISTENCY.md](docs/CLOCK-PERIOD-CONSISTENCY.md)
and [docs/submission-readiness-2027-01-18.md](docs/submission-readiness-2027-01-18.md).

**The clock is a single source of truth.** `CLOCK_HZ` is a built-in
assembler symbol read from the chip's own `src/config.json`, and every
protocol program derives its bit period from it:

```
.equ uart_bit_period, CLOCK_HZ / 9600      ; 4166 cycles -> 9601.5 baud
.equ spi_bit_period,  CLOCK_HZ / 1000000   ; 40 cycles   -> 1.000 MHz
.equ i2c_bit_period,  CLOCK_HZ / 100000    ; 400 cycles  -> 100.0 kHz
```

That matters more than it looks: before this, the bit periods were
literals computed for the old 60 MHz clock, so at 40 MHz they ran at
**2/3 of their claimed rates** — I2C 100 kHz had become 66.7 kHz, below
the fast-mode floor. A test now fails if any shipped program carries a
hard-coded bit period.

### The history

The physical design closes. Measured from the **released** run
(`v1.0-tapeout`):

| check | result |
|---|---|
| Routing DRC | **0 violations** |
| Setup / hold slack | **+5.042 ns / +0.132 ns** |
| Setup / hold violations | **0 / 0** |
| KLayout DRC | 29 rule tables; every geometry rule clean |
| **Tiny Tapeout precheck** | **run — the die's geometry is clean; see below** |
| **Gate-level simulation** | **passes, and the netlist agrees with the RTL** |
| Power | 40.96 mW |
| GDSII | 64 MB, streamed out |

Four minimum-*density* findings remain on Metal2/3/4 and TopMetal1, because
the IHP PDK ships only Metal1 fill cells — there is nothing to place on the
higher layers. That is a PDK limitation, not a design defect, and it is
recorded rather than hidden. The full picture, including what is **not**
claimed, is in [docs/FLOW-STATUS.md](docs/FLOW-STATUS.md).

The precheck has now been run on this repository, and it PASSES

**This is stated here because the competition's submission bar is "a
link to your public repository with their RTL, tests and a passing
GDS/precheck" -- and the precheck had never been run on this
repository at all.** The `gds` job failed, and `precheck`, `gl_test` and
`viewer` all `needs: gds`, so all three were skipped.

It has now been run on the current artefacts, with the precheck's own
entry point, in the precheck's own container:

```
INFO: Precheck passed for /work/work/gds/tt_um_jane_street.gds! 🎉
PRECHECK_RC=0
```

**And on the artefact that would actually be submitted.** The run above
was on the 2026-12-26 build. The GDS that ships is the 25 ns one, so the
precheck was re-run on *that* — byte-for-byte the committed blobs
(`sha256 525efc68…` for the GDS, `93eba8e3…` for the LEF) — and it
passed again. The precheck's own summary table:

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

The full transcript, verbatim and with its provenance, is in
[docs/precheck-25ns-transcript.txt](docs/precheck-25ns-transcript.txt).

| check | released (`v1.0`) | **current** |
|---|---|---|
| KLayout SG13CMOS5L DRC | PASS | **PASS** |
| KLayout pin label overlapping drawing | PASS | **PASS** |
| KLayout zero area | PASS | **PASS** |
| Boundary check | PASS | **PASS** |
| Cell name check | PASS | **PASS** |
| Analog pin check | PASS | **PASS** |
| Verilog syntax check | PASS | **PASS** |
| KLayout Checks (forbidden layer) | FAIL: TopMetal1 | **PASS** |
| Layer check | FAIL: the same finding | **PASS** |
| Pin check | FAIL: the released LEF's format | **PASS** |
| **overall** | **fail** | **PASS** |

The run took an hour and a half; the DRC alone is most of that, and
it derives connectivity over a 64 MB GDS.

**The die's geometry is clean.** The full `ihp-sg13cmos5l` DRC deck ran
over the 64 MB released GDS -- all 29 tables, FEOL and BEOL both
enabled -- and reported zero violations.

What failed on the released artefact was the shuttle's *assembly* rules,
and what the table above says about it is a statement about **the
artefact**, not about the flow. The flow's config says
`FP_PDN_MULTILAYER = 0`, so the power grid is single-layer on Metal4 and
the TopMetal1 finding is gone -- the current GDS has **zero** TopMetal1
shapes, against 767 in the released one.

The one that is not resolved by config is the **pin check**, and it is
about the released LEF rather than about the flow.

The precheck parses the LEF with `RECT (\S+) (\S+) (\S+) (\S+) ;` and
needs an `ORIGIN` line. The **released** LEF has `RECT  ` with two
spaces on all 146 lines, no `ORIGIN`, and `VIA`/`VIARULE` blocks and a
`UNITS` block -- which is **KLayout's** LEF writer, not Magic's.

**The flow's own Magic writes the format the precheck parses.**
Measured, over the released DEF with the PDK's tech file, exactly as
LibreLane's `Magic.WriteLEF` step does:

```
  RECT lines: 460862, parseable by the precheck's regex: 460862
  ORIGIN line present: True
  VIARULE statements: 0
```

Every single RECT line parses. So the next build's LEF is the one the
precheck can read, and the pin check has never actually run against
this design -- on 2026-12-11 it failed on a missing path, before it
read a file.

The full analysis and the measurements are in
[docs/PRECHECK-BLOCKERS.md](docs/PRECHECK-BLOCKERS.md).

### The CI build after the release, and what was wrong with it

The CI build that followed the release **failed**, and the reason was
measured rather than guessed:
[CI run 48857041916](https://github.com/pryzmatpl/tt-jane-street/actions/runs/48857041916)
died at the very last gate with **17 setup violations at the slow corner**
(`nom_slow_1p08V_125C`, worst −1.3487 ns, fmax 54.50 MHz against the
58.8 MHz the design asks for). Every other gate in that run passed,
including LVS ("Circuits match uniquely.").

Three things were wrong, and all three are fixed in `src/config.json`:

1. **The resizer repaired the wrong corner.** It reported *"No setup
   violations found"* because it works on `DEFAULT_CORNER`
   (`nom_typ_1p20V_25C`), where this design has +5.34 ns of slack and so
   nothing to repair. The slow corner is 6.7 ns worse and was never looked
   at. `RSZ_CORNERS` now names the slow corner.
2. **`MAX_FANOUT_CONSTRAINT 0` was read as "no limit"; it is not.** It
   reaches the SDC as `set_max_fanout 0.0000` — a limit nothing can meet —
   so every net is counted as a violation (53,104 of them), and the
   resizer is left free to build the very long nets that made the slow
   path miss. A real limit is back.
3. **The power grid used TopMetal1**, which the Tiny Tapeout precheck
   *forbids* on this PDK, because it is reserved for the chip-level grid
   that runs over all the tiles. The released GDS carries 739 TopMetal1
   shapes and would fail the precheck's forbidden-layer check. The grid is
   now single-layer on Metal4.

**The first two are measured fixed.** A flow run with the corrected
config reaches the resizer and reports, on the **slow** corner:

```
+ define_corners nom_slow_1p08V_125C
+ repair_timing -verbose -setup -setup_margin 0.025 ...
[INFO RSZ-0098] No setup violations found
+ repair_timing -verbose -hold -setup_margin 0.025 -hold_margin 0.05 ...
[INFO RSZ-0033] No hold violations found.
```

and the step's metrics say `design__violations = 0`.

The corner line is the part that matters. In the failing CI run the
resizer was on `nom_typ_1p20V_25C`, where this design has +5.34 ns of
slack and so there was nothing to repair — the same message, on a
corner where it meant nothing. Now it is on the corner that failed,
and the message means what it says.

The measurements behind each of these are in
[docs/FINDINGS-2026-12-26.md](docs/FINDINGS-2026-12-26.md).
The CI job's own log is analysed in
[docs/CI-FAILURE-48857041916.md](docs/CI-FAILURE-48857041916.md).

### The 12 violations that were left, and what they were made of

With the corner fixed, the run finished with **12 setup violations at
the slow corner** instead of 17 — all of them from **one** startpoint,
`g_engine[0].pc[5]`, the program counter's bit 5.

The violating path is 46 cells, and **26 of them are buffers the
resizer inserted itself**:

| part of the path | cells | delay |
|---|---|---|
| wire-length repair buffers | **26** | **8.937 ns** |
| fanout repair buffers | 4 | 1.355 ns |
| clock tree | 5 | 1.346 ns |
| **the design's own logic** | **11** | **3.230 ns** |

The logic has 3.23 ns against a 17 ns budget. **The repair buffers are
10.29 ns of the 19.78 ns arrival.**

They come from one step. `repair_design` is told to keep every net under
a wire-length cap, and OpenROAD computes the cap below which splitting a
net makes the delay *worse*, and prints it:

```
[WARNING RSZ-0065] max wire length less than 4671u increases wire delays.
```

The cap was **200 µm** — forty-seven times below that. So the repair was
told to split nets that were already short enough, and it did: **11,039
buffers in 4,372 nets**. The net that starts the path spans 936 µm, and
the repair cut it into twenty pieces of about 40 µm and drove each
through a minimum-size buffer worth ~0.34 ns. The **released, passing**
design has **none** of these buffers, and its worst interconnect in the
whole design is 0.73 ns.

And the 11,039 buffers bought almost nothing in congestion: Metal3's
congestion units went **5,287 → 5,245** across the repair — slightly
*better*.

**So the cap was raised to OpenROAD's own safe threshold — 4,671 µm —
and it was measured, and it is WORSE on both counts.**

| the cap | setup violations | worst setup slack | max-slew violations |
|---|---|---|---|
| 200 µm | **12** | −1.3196 ns | **0** |
| 4,671 µm | 149 | −5.8210 ns | 393 |

The reason is not obvious, and it is worth stating: **the wire-length
repair buffers were doing two jobs.** They split the long nets, *and*
they split them into pieces short enough to have a legal slew. This
design's nets are long — `net4590` spans 712 µm even after the repair —
and every fanout buffer is a minimum-size `buf_1` (7,726 of them, in
both runs). A minimum-size buffer driving a 712 µm net has a **6.79 ns**
output slew, against the library's own limit of 2.5074 ns. Remove the
wire buffers and 393 nets go over that limit, and the slew on them is
what eats the setup margin.

**So the cap stays at 200 µm, and the real problem is elsewhere.** The
nets are long because the design routes on **three** layers (Metal2,
Metal3, Metal4) where the released design routed on **four** — it used
TopMetal1, which the precheck *forbids* on this PDK. The released
design's +5.042 ns is therefore **not** a comparable measurement: it had
a layer this design cannot use.

Making the nets shorter is a design change, not a flow setting, and it
is the next thing to try.

The full measurement is in
[docs/TIMING-12-VIOLATIONS.md](docs/TIMING-12-VIOLATIONS.md).

### Everything that moves is pinned

The CI's baseline used to move under it. The `ttihp27a` action tag was
**moved** on 2026-12-23, from the commit that produced every artefact
measured in `docs/` to one that installs LibreLane 3.1.0 instead of
3.1.0rc1 — and `tt-support-tools`' `main` moved with it, changing the
precheck's rules. Both are now pinned to commit SHAs, and the CI has a
step that fails with the **number** when the slow corner misses, rather
than leaving it to the flow's own deferred-error gate at the end of a
three-and-a-half hour run.

The artefact set (GDS, DEF, LEF, ODB, netlists, SDF/LIB at three corners,
SPEF, metrics) is published on the Releases page. The GDS is 64 MB, too
large for a git history, so it ships as a release asset; `make images`
renders the pictures below from it.

## The die

![The full die](docs/img/die-full.png)

Every layer of the streamed-out GDS, flattened. The pads ring the edge,
the horizontal bands are the power grid, and the fine coloured texture is
the standard-cell array with the metal stack above it. 1724.16 x 710.64 µm.

![Routing layers only](docs/img/die-metal.png)

The same die with only Metal1 through TopMetal1. The regular horizontal
bands are the power straps; the irregular mesh is signal routing.

<table>
<tr>
<td width="50%"><img src="docs/img/zoom-1.png" alt="22% of the die"></td>
<td width="50%"><img src="docs/img/zoom-2.png" alt="7% of the die"></td>
</tr>
</table>

![A single standard-cell cluster](docs/img/zoom-3.png)

At the bottom of the zoom range individual cells resolve: diffusion in
green, the polysilicon gates in red-brown, contacts and Metal1 above them.

![Layer by layer](docs/img/layers.png)

The same window, one layer at a time, so the stack can be read in order.
The colours and layer numbers are the IHP PDK's own.

![Layer legend](docs/img/legend.png)

## Writing a program

Programs are assembled by `tools/jas.py`. The language is small on
purpose: it has exactly the instructions a protocol needs and nothing
else.

```asm
; A UART transmitter at 9600 baud on pin 0.
;
; The bit period is 6250 cycles at 60 MHz, and it is a NUMBER IN THE
; PROGRAM -- the same silicon runs 115200 baud with a different
; program.

        .equ uart_bit_period, 6250
        .include uart.asm
        .org 0
        set 0x55              ; the byte to send
        jmp uart_tx_byte
```

```
$ python3 tools/jas.py program.asm -o program.hex
jas: program.asm -> program.hex (33 words, 33 slots)
```

The examples are in [programs/](programs/):

| Program | What it does |
|---|---|
| [demo.asm](programs/demo.asm) | the smallest thing that exercises the engine |
| [uart.asm](programs/uart.asm) | a UART transmitter and receiver |
| [spi.asm](programs/spi.asm) | an SPI master, mode 0 |
| [i2c.asm](programs/i2c.asm) | an I2C master, 100 kHz |

### The ten example protocols

Each of these is **proven by decoding the wire**: a receiver written
from the protocol specification reads the bytes back, so a program that
shifts the wrong way cannot pass. The rules the programs follow, and
the limits they run into, are in
[ENGINE-CAPABILITIES.md](docs/ENGINE-CAPABILITIES.md).

| Program | Protocol | What makes it interesting |
|---|---|---|
| [uart_tx.asm](programs/uart_tx.asm) | UART 8N1 | the OUT/POP shift arithmetic; LSB first |
| [spi_pair.asm](programs/spi_pair.asm) | SPI mode 0 | **two engines** -- one drives the data, one the clock |
| [i2c_pair.asm](programs/i2c_pair.asm) | I2C 100 kHz | **two engines**, and an open-drain bus |
| [onewire.asm](programs/onewire.asm) | one-wire 16 kbit/s | clockless; the slave's response is timed |
| [modbus.asm](programs/modbus.asm) | Modbus RTU | framed, with a 3.5-character gap |
| [can.asm](programs/can.asm) | CAN 500 kbit/s | the protocol *is* the physics |
| [lin.asm](programs/lin.asm) | LIN 19200 baud | **the host supplies the clock** |
| [jtag.asm](programs/jtag.asm) | JTAG boundary scan | the registered side-set |
| [manchester.asm](programs/manchester.asm) | Manchester biphase | the clock *is* the data |
| [pwm.asm](programs/pwm.asm) | PWM | a number in a duty cycle |

```
$ python3 test/test_protocols.py
18/18 passed

$ python3 test/test_protocol_examples.py
24/24 passed
```

### The same protocols, on the RTL

The tests above run the programs against `tools/engine.py`, which is a
**model** of the engine written from `src/pio.sv`.  The model is
cycle-accurate and the assembler is checked against the RTL, but
neither of those checks that the model and the silicon agree on what a
program *does*.

So the protocols also run on the RTL itself.
[`test/tb_protocol_dump.v`](test/tb_protocol_dump.v) loads a program
into the real RTL over the real host bus, runs it, and writes the pin
levels out one per cycle;
[`tools/check_protocols_on_rtl.py`](tools/check_protocols_on_rtl.py)
decodes that file with the **same receivers** the model tests use, and
with `--compare-model` diffs the model's trace against the RTL's cycle
for cycle.

| Protocol | on the RTL | model vs RTL |
|---|---|---|
| UART 8N1 | ✅ a receiver reads 0x41 back, stop bit valid | agree |
| SPI mode 0 | ✅ the byte comes out MSB first | agree |
| I2C 100 kHz | ✅ SCL period 400 cycles = 100 kHz | agree |
| Modbus RTU | ✅ byte 0x5A read back, gap 160 389 cycles | agree |
| CAN 500 kbit/s | ✅ the start of frame is dominant | agree |
| Manchester | ✅ transitions evenly spaced 20 cycles apart | agree |
| PWM | ✅ high 10 002 cycles, period 40 005 cycles | agree |

Three programs are deliberately **not** in that table: LIN and JTAG are
clocked by the host and one-wire reads its own line back, so the
testbench has to drive a host pin as well as run the program.  That
stimulus is not built yet, and the table says so rather than counting
them as tested.

**And the RTL run found a real bug.** SPI needs two engines, and
watching the two halves come out misaligned found it: the chip latched
the engine index for a write when the write *started*, so a write to
the `ENGINE` register committed against the *previous* engine, and
`HR_ENGINE` had no offset of its own so it fell through to the PC's.
Together those meant "load engine 1's program" put the program into
engine 0 and moved engine 0's program counter.  The chip has four
engines and no host could use more than one.  Both are fixed in
`src/pio.sv`, and the commit that fixes them explains why the existing
testbench never met it: it never addresses a second engine.

## Building and testing

```
$ python3 test/run_tests.py -v
21/21 tests passed

$ make -C test test-rtl
```

The assembler tests need nothing but Python. The RTL testbench needs
`iverilog`. The cocotb test in `test/test.py` is the one the Tiny
Tapeout CI runs.

## What makes it a protocol emulator

Two things, and both are load-bearing.

**The delay is sixteen bits.** The timing primitive of a serial
protocol is the bit period, and a bit period is a number of clock
cycles. At 60 MHz, 9600 baud needs 6250 cycles. Twelve bits reaches
4095 — 14.6 kbaud. Six bits reaches 63, which is useless for any
framed protocol. Sixteen bits reaches 65535, and covers every baud
rate a serial protocol uses.

**The side-set has one bit per pin.** Which pins an engine drives, and
to what level, is a separate 32-bit word fetched alongside the
instruction. It has to be: fourteen pins need fourteen mask bits and
fourteen value bits, and that does not fit in an instruction word that
also has to carry a sixteen-bit delay.

Both of these were found by a test failing, and both are described in
[docs/VERIFICATION.md](docs/VERIFICATION.md).

## Repository layout

```
src/          the RTL
  project.sv     the top level -- the pin map and the host bus
  pio.sv         the protocol engine bank
  config.json    the OpenLane configuration

tools/
  jas.py        the assembler

programs/     example protocol programs

fpga/         the FPGA front -- the SAME RTL, on an ALINX AX7010
  README.md      what it proves, and the measured router/placer choices
  build.sh       yosys -> nextpnr -> fasm2frames -> xc7frames2bit
  validate.sh    load it over JTAG and run the two-program property test
  rtl/           the JTAG bridge, the BSCANE2 scan path, the host tool
  synth/         the yosys script and the Xilinx constraints
  tb/            the two programs the property test compares

test/
  run_tests.py  the assembler tests (no simulator needed)
  test_jas.py   the same tests, for pytest
  test.py       the cocotb test the TT CI runs
  tb_jane_street.v  the RTL testbench
  Makefile

docs/
  ARCHITECTURE.md  how the chip works
  VERIFICATION.md  how it is verified, and what is not
  BLOG.md          the project write-up
  AREA-BUDGET.md   why the design is the size it is
  FLOW-STATUS.md   the physical flow: what closed, what did not
  TOOLCHAIN.md     the two toolchain upgrades the flow needed
  submission-readiness-2027-01-18.md  the twenty-gate ledger
  precheck-25ns-transcript.txt  the precheck's own transcript, verbatim
  fpga-validation/README.md  the FPGA run record, including a failing test
  SOCIAL-POST-TEMPLATES.md   X + LinkedIn templates for this project
```

## The FPGA front

The design's central claim is falsifiable: **load two different
programs into the same chip and it must produce two different
waveforms.**

`fpga/` tests exactly that, on a real board (an ALINX AX7010,
Zynq-7000 `xc7z010-clg400`), over JTAG. It loads the bitstream, loads
program A and program B — differing only in their delay fields — and
compares the two duty cycles.

The FPGA top level instantiates the chip **verbatim**: `fpga/synth/
synth.ys` reads `../src/pio.sv` and `../src/project.sv`, this
repository's own sources. There is no second copy of the RTL, so the
bitstream cannot drift away from the chip being submitted.

**Where this actually is.** The bitstream **builds** — `route11`
converged, `jane.fasm` and `jane.bit` exist, and it **loads onto the
board** (`Load SRAM: 100.00%`, `Done`). The board is detected over JTAG
(`0x4ba00477` ARM A9, `0x3722093` Zynq xc7z010).

The **two-program property test does not pass yet**, and this README
does not claim that it does. Both programs assemble and load, and they
differ only in their delay fields, but both duty cycles come back
`0.000`: every chip register reads zero, including one written a command
earlier, while the TAP itself reads its idcode correctly. The cause is
diagnosed — `rst_n` is on PL_KEY1 with no pull-up, so the floating
active-low reset holds the chip in reset — and a `PULLUP true` has been
added to `fpga/synth/jane.xdc`. The gate stays open until the two duty
cycles actually differ.

See [fpga/README.md](fpga/README.md) and
[docs/fpga-validation/README.md](docs/fpga-validation/README.md).

## A write-up of the project

[docs/BLOG.md](docs/BLOG.md) is the project write-up: the architecture,
the timing fight and what the numbers were, the bit-period defect that
would have silently shipped the wrong baud rates, the gate-level
finding that had to be retracted, and what is **not** verified.

The social post templates for this project — an X thread, a LinkedIn
post, and the table that says where every number comes from — are in
[docs/SOCIAL-POST-TEMPLATES.md](docs/SOCIAL-POST-TEMPLATES.md).

## Licence

Apache-2.0. See [LICENSE](LICENSE).

The design is original. The reference architecture this was developed
alongside is the PRIZM ProtoEMU, and the parts of it that carried over
are the PIO engine concept and the side-set timing discipline; the
instruction format here is different, and was re-cut to fit the Tiny
Tapeout tile budget.
