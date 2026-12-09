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
| Protocol pins | 15 (5 bidirectional, 4 sampled, 6 driven) |
| Host pins | the remaining 9 (write strobe, address, data, ack) |
| Engines | 4, each with a 64-word instruction memory |
| Instructions | 9 operations, a 32-bit word |

The full description is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Tapeout status

The physical design closes. Measured from the final run:

| check | result |
|---|---|
| Routing DRC | **0 violations** |
| Setup / hold slack | **+5.042 ns / +0.132 ns** |
| Setup / hold violations | **0 / 0** |
| KLayout DRC | 29 rule tables; every geometry rule clean |
| Power | 40.96 mW |
| GDSII | 64 MB, streamed out |

Four minimum-*density* findings remain on Metal2/3/4 and TopMetal1, because
the IHP PDK ships only Metal1 fill cells — there is nothing to place on the
higher layers. That is a PDK limitation, not a design defect, and it is
recorded rather than hidden. The full picture, including what is **not**
claimed, is in [docs/FLOW-STATUS.md](docs/FLOW-STATUS.md).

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
instruction. It has to be: fifteen pins need fifteen mask bits and
fifteen value bits, and that does not fit in an instruction word that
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

test/
  run_tests.py  the assembler tests (no simulator needed)
  test_jas.py   the same tests, for pytest
  test.py       the cocotb test the TT CI runs
  tb_jane_street.v  the RTL testbench
  Makefile

docs/
  ARCHITECTURE.md  how the chip works
  VERIFICATION.md  how it is verified, and what is not
  AREA-BUDGET.md   why the design is the size it is
  FLOW-STATUS.md   the physical flow: what closed, what did not
  TOOLCHAIN.md     the two toolchain upgrades the flow needed
```

## Licence

Apache-2.0. See [LICENSE](LICENSE).

The design is original. The reference architecture this was developed
alongside is the PRIZM ProtoEMU, and the parts of it that carried over
are the PIO engine concept and the side-set timing discipline; the
instruction format here is different, and was re-cut to fit the Tiny
Tapeout tile budget.
