# Jane Street Protocol Emulator

A programmable protocol-emulator ASIC. **The protocol lives in the
program, not in the silicon.**

There is no UART, no SPI controller and no I2C controller in this chip.
There is a bank of small instruction-memory state machines that read a
program one instruction per clock and drive the pins directly. Load a
different program after the die is fabricated and the chip speaks a
protocol nobody predicted.

That is what the competition asked for:

> The real test is whether someone can write a brand new program for
> your chip after it's been made and have it speak a protocol you never
> planned for.

![The die](img/die-full.png)

## How it works

Four **PIO engines**. Each has a 64-word instruction memory, a program
counter, an output shift register, an input shift register, a delay
counter, and a side-set register that says which pins it is currently
driving. One instruction per clock. No pipeline, no hazards, no
privilege system — the value is that it is general, not that it is fast.

The four engines are independent, and their side-sets are OR-ed onto a
shared pin bus, so one engine can drive a clock while another drives
data on the same wire at the same time.

The instruction word is 32 bits:

| field | bits | meaning |
|---|---|---|
| opcode | `[31:24]` | one-hot: NOP, SET, IN, OUT, PUSH, POP, WAIT, JMP |
| delay | `[23:8]` | cycles to hold after the instruction |
| pin | `[7:3]` | which pin an IN/OUT/SET/Wait acts on |
| level | `[2]` | the level, for the instructions that set one |
| condition | `[1]` | the polarity, for WAIT |
| aux | `[0]` | the next slot holds an auxiliary word |

A side-set instruction takes **two slots**: the instruction and its
auxiliary word, which carries the pin mask and the level. The side-set
persists until the next instruction that changes it.

The delay field is why the timing is exact. A bit period is a **number
in the program**, counted in clock cycles, so the same silicon runs a
UART at 9600 baud or at 115200 with a different program — and at any
clock rate, because the number is relative to the clock.

## How to use it

Load a program over the host bus, then let the engines run.

The host bus is narrow, because the Tiny Tapeout pin budget is 24 pins
and the protocols need most of them:

| signal | pin | direction | meaning |
|---|---|---|---|
| `HOST_WE` | `ui[0]` | in | write strobe |
| `HOST_A0..2` | `ui[3:1]` | in | the window register |
| `HOST_D0..3` | `uio[7:4]` | inout | the data, one nibble per cycle |
| `HOST_ACK` | `uo[0]` | out | the write was accepted |
| `HOST_RVALID` | `uo[1]` | out | the read data is on `uio[7:4]` |

A 32-bit word takes eight nibble cycles, least significant nibble
first. The window register selects what is being addressed:

| window | register | window | register |
|---|---|---|---|
| 0 | PC | 5 | ENABLE |
| 1 | OSR | 6 | IRQ_FLAG |
| 2 | ISR | 7 | PIN_OUT |
| 3 | DELAY | 8 | ENGINE (which engine the window shows) |
| 4 | PIN_MAP | 9 | INSTR_ADDR (which word INSTR_DATA writes) |

Shipping a program is therefore: set window 8 to the engine, then for
each word set window 9 to the index and window 10 to the word, then set
window 5 to 1 to enable.

`tools/jas.py` assembles the programs. Four are included — `demo`,
`uart`, `spi`, `i2c` — and each assembles to the words above.

## Pinout

The 24 pins are split between the protocol and the host:

- **`uio[3:0]`** — the bidirectional protocol bus. The engines drive and
  sample these.
- **`ui[7:4]`** — four sampled-only protocol inputs.
- **`uo[7:2]`** — six driven-only protocol outputs.
- **`ui[3:0]`, `uio[7:4]`, `uo[1:0]`** — the host bus above.

So a program has 15 protocol pins to work with: 5 bidirectional, 4
input-only, 6 output-only.

## What is in this repository

| path | what |
|---|---|
| `src/project.sv` | the top level: pads, host bus, pin mux |
| `src/pio.sv` | the engine bank |
| `programs/` | four example programs |
| `tools/jas.py` | the assembler |
| `tools/gdsread.py`, `tools/gdsrender.py` | render the GDS to PNG |
| `docs/ARCHITECTURE.md` | the design in full |
| `docs/VERIFICATION.md` | what is tested and how |
| `docs/FLOW-STATUS.md` | the physical flow, including what is not claimed |

## Test

```console
cd test && make
```

Three layers: the assembler tests (no simulator needed), a Verilog
testbench that drives the chip and checks the waveform its program
describes, and a cocotb test that drives the chip through the host bus
the way a program loader would.

The RTL testbench checks the property this whole design exists for:
that two different programs produce **different** waveforms. A chip
that produced the same waveform for both would be running a hardwired
protocol.

## Tapeout status

| check | result |
|---|---|
| Routing DRC | 0 violations |
| Setup / hold slack | +5.042 ns / +0.132 ns |
| Setup / hold violations | 0 / 0 |
| KLayout DRC | 29 rule tables, every geometry rule clean |
| Power | 40.96 mW |
| Area | 8x4 tiles, 1724.16 x 710.64 µm |
| GDSII | 64 MB, streamed out |

Four minimum-*density* findings remain on Metal2/3/4 and TopMetal1,
because the IHP PDK ships only Metal1 fill cells — there is nothing to
place on the higher layers. That is a PDK limitation, not a design
defect, and it is recorded in `docs/FLOW-STATUS.md` rather than hidden.

The GDS and the rest of the artefact set are on the Releases page: it
is 64 MB, so it does not live in the git history.

## Licence

Apache-2.0. See [LICENSE](../LICENSE).
