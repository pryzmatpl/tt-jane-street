# The FPGA front — the same RTL, on a real board

The Jane Street chip is a **protocol emulator**: the protocol lives in a
*program* loaded into the chip, not in hardwired controllers.  The
design's central claim is therefore falsifiable on a board:

> load two different programs into the same silicon and the chip must
> produce two different waveforms.

That is what `fpga/validate.sh` tests, on an ALINX AX7010 (Zynq-7000
`xc7z010-clg400`), over JTAG.

**What this does and does not prove is stated up front, because the
difference matters.**  A Zynq-7000 is 28 nm Xilinx FPGA fabric; the
Jane Street die is 130 nm IHP standard cells.  Running the RTL on the
board proves the **logic** is right on real silicon.  It proves nothing
about the taped-out die's timing, power, area or foundry DRC — those
are in this repository's own docs, measured on the real flow.

---

## The RTL is the same RTL

This is the part that makes the FPGA proof worth anything.

`fpga/synth/synth.ys` reads:

```
read_verilog -sv ../src/pio.sv
read_verilog -sv ../src/project.sv
```

— **this repository's own sources**, the same files the Tiny Tapeout
flow reads and the same files the gate-level netlist was built from.

There is no second copy of the RTL anywhere in the FPGA flow.  If a
change lands in `src/`, the FPGA picks it up on the next build and
nothing else has to be edited.  A port that were a re-implementation
would prove nothing about the chip being submitted; this one is not.

The two files the FPGA *does* own are the board around the chip:

| file | what it is |
|---|---|
| `fpga/rtl/jane_top_x.v` | the FPGA top level: clock, reset, host bus, protocol pins, and the BSCANE2 scan path |
| `fpga/rtl/jane_jtag_bridge_x.v` | the bridge from the chip's 4-bit nibble-wide host bus to the JTAG master |
| `fpga/rtl/jane_jtag.cpp` | the host-side JTAG tool (C++), linked against openFPGALoader's own objects |

---

## The flow

```
yosys          -> build/jane.json      the netlist
nextpnr-xilinx -> build/jane.fasm     place & route, + build/report.json
fasm2frames    -> build/jane.frames   the configuration frames
xc7frames2bit  -> build/jane.bit      the bitstream
```

```bash
./fpga/build.sh          # on the host, with the openXC7 toolchain
./fpga/validate.sh       # load it over JTAG and run the two programs
```

`validate.sh` does five things:

1. loads the bitstream into the PL over JTAG;
2. reads the JTAG chain back, proving the board is there and the
   bitstream is loaded;
3. assembles **program A** and **program B** with this repository's own
   assembler (`tools/jas.py` — the same one the tape-out would use);
4. loads each program into engine 0 over JTAG and samples the protocol
   pin;
5. **compares the two duty cycles.**

Step 5 is the test.  The two programs differ *only* in their delay
fields — same side-set, same loop, same pin.  If the chip produced the
same waveform for both, it would be running a hardwired protocol and
the design would be pointless.  The threshold (the two duty cycles must
differ by at least 0.20) is stated in the script and printed with the
result.

The JTAG sampling rate is much slower than the chip's 50 MHz clock, so
the samples are a **sparse** view of the waveform, not a scope capture.
That is why the property tested is the duty cycle over many samples,
not an exact edge count.

---

## The board

Confirmed present, over JTAG, with `openFPGALoader --detect`:

```
index 0:
	idcode   0x4ba00477
	type     ARM cortex A9
	irlength 4
index 1:
	idcode 0x3722093
	manufacturer xilinx
	family zynq
	model  xc7z010
	irlength 6
```

The cable is a Digilent HS2 on an FT232H (`0403:6014`, bus 005 device
002).  The bitstream goes into the PL's **volatile** configuration: a
Zynq-7000's QSPI flash cannot be written from the JTAG side
(openFPGALoader says so outright), so the design has to be reloaded
after every power cycle until a PS boot image takes over.

---

## The measurements that shaped the flow

These are the choices that were **measured**, not defaulted.  Each is
overridable so it can be re-measured.

| choice | what was measured |
|---|---|
| `--router router2` | `router1` ran for **19 h 09 m** and never converged: router iteration 99,000, with the overused-net count oscillating between **280 and 500** instead of falling toward zero.  `router2` converges. |
| `--placer sa` | the heap placer **stalled** on this design: four analytical iterations, then no progress for over **thirteen minutes** on a 16085-cell design.  The CORDIC sibling's board build used the heap placer and converged, but that design is ~10× smaller (~1500 cells; most of the difference being the 8192 flip-flops of the engine bank's instruction memory). |
| `--threads 16` | with all 24 host cores, nextpnr **dies part way through the routing with no error message** — the process just goes away.  Four threads routes the same design without trouble; 16 is the middle ground. |

Override any of them:

```bash
NPNR_ROUTER=router1 NPNR_PLACER=heap NPNR_THREADS=4 ./fpga/build.sh
```

The design's size, measured by nextpnr on `xc7z010clg400-1`:

```
SLICE_LUTX:    8065/  17600    45%
SLICE_FFX:    8973/  35200    25%
```

— 17 169 cells placed.  The flip-flops are the instruction memory: four
engines × 32 words × 32 bits = 4096 bits of program storage, plus the
engine state.

---

## The clock, stated honestly

The chip is timed for **40 MHz** (25 ns) on the ASIC side, because
that is what closed the slow corner on the IHP 130 nm flow.

The AX7010's oscillator is 50 MHz, and `build.sh` targets 50 MHz by
default.  **The FPGA is not timed at the ASIC's 40 MHz**, and the
`nextpnr` report says so:

```
Info: Max frequency for clock 'u_bridge.clk': 56.77 MHz (PASS at 50.00 MHz)
```

The protocol's timing is the `DELAY` field of each instruction, counted
in **clock cycles**, so the bit period is a number in the program and is
exact at any clock rate — the chip has no internal divider.  The
programs in `programs/` derive their periods from the chip's own
`CLOCK_PERIOD` (see `docs/CLOCK-PERIOD-CONSISTENCY.md`), so they mean
the same thing on the board and on the die.

---

## route11: the congestion weight, and why route9 diverged

`nextpnr`'s own help says of `--router2-cong-mult`:

> how much the present-congestion weight grows per router iteration
> (default 2.0; smaller converges more slowly but **STOPS LARGE DESIGNS
> DIVERGING**)

Every route up to route9 diverged, and every one of them has the same
shape: the router converges to a minimum, turns around, and climbs until
nextpnr's 100-iteration ceiling kills it with **no `.fasm` written**.

| route | `--router2-cong-mult` | best (min) overused | last | ratio | outcome |
|---|---|---|---|---|---|
| route5 | 0.25 | 1392 (iter 34) | 12930 (iter 99) | 9.3x | iteration ceiling, no `.fasm` |
| route8 | 2.0 (default) | 6895 (iter 7) | 7529 | 1.09x | diverged |
| route9 | 0.5 | 1498 (iter 28) | 3252 (iter 47) | **2.17x** | diverged |
| route10 | 0.25 | — | — | — | superseded |
| **route11** | **0.1** | **0** | **0** | **1.0x** | **converged** |

route9 is the clearest measurement yet, because it got far enough to
show the full turn-around: it descended monotonically from 30476 to
**1498 at iter 28**, then rose for **nine consecutive iterations** to
3252 — 217% of its best value — with the wire count climbing in step
(488k → 494k), which is the router adding wires to a layout it is
losing. It was killed at iter 47 rather than left to run to the
ceiling, because the trend was already route5's.

**route11 converged**, at `--router2-cong-mult 0.1` with
`--router2-bb-budget` and `--router2-bb-expand-max 3`. The overused-net
count fell `2 2 2 2 1 1 1 0` to **zero** and nextpnr reported
`Info: Program finished normally.` The result is a real bitstream:
`jane.fasm` (14 847 461 B) and `jane.bit` (2 083 907 B), closing at
**51.35 MHz** against a 50 MHz constraint.

**Those three flags were not in `build.sh`.** The build script was
passing nextpnr's **default** congestion multiplier of 2.0 — the value
route8 diverged on. They are in `build.sh` now, with this table in its
header, and they are overridable (`NPNR_CONG_MULT`, `NPNR_NO_BB_BUDGET`)
because the point of a measured setting is that it can be re-measured.

route9's log is preserved as `~/jane-route9-logs/route9-nextpnr.log.diverged`.
The divergence is evidence, not a failure to be tidied away.

## The board load, and the gate that is still open

The bitstream **loads onto the board**:

```
Load SRAM: [==================================================] 100.00%
Done
Shift IR 35
ir: 1 isc_done 1 isc_ena 0 init 1 done 1
```

and the chain reads back afterwards (`--detect` → `0x4ba00477` ARM A9,
`0x3722093` Zynq xc7z010).

**The two-program property test does not pass yet**, and this file does
not pretend otherwise. Both programs assemble and load, and they differ
only in their delay fields, but both duty cycles come back `0.000` —
every chip register reads `0x00000000`, including one written a command
earlier, while the TAP itself reads its idcode correctly.

The cause is the reset: `rst_n` is on PL_KEY1 (pin N15) with **no
pull-up**, and `rst_n` is active low, so a floating pushbutton pin holds
the whole chip in reset. `set_property PULLUP true [get_ports rst_n]`
has been added to `fpga/synth/jane.xdc`. The gate stays open until the
two duty cycles actually differ — see `docs/fpga-validation/README.md`
for the full record.

route9 is the clearest measurement yet, because it got far enough to
show the full turn-around: it descended monotonically from 30476 to
**1498 at iter 28**, then rose for **nine consecutive iterations** to
3252 — 217% of its best value — with the wire count climbing in step
(488k → 494k), which is the router adding wires to a layout it is
losing. It was killed at iter 47 rather than left to run to the
ceiling, because the trend was already route5's.

route10 therefore runs `--router2-cong-mult 0.25` and keeps
`--router2-bb-budget`, which sizes each net's routing box from timing
criticality (tight for critical nets, loose for slack nets) instead of
growing every box on congestion — growing the boxes is what makes the
congestion weight grow at all.

route9's log is preserved as `~/jane-route9-logs/route9-nextpnr.log.diverged`.
The divergence is evidence, not a failure to be tidied away.
