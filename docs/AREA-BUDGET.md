# The area budget

## The constraint

Jane Street's allocation is 8x4 Tiny Tapeout tiles, about **1.0 mm²**
of nominal tile area. At roughly 202 µm × 155 µm per tile that is
1616 µm × 620 µm.

Their guidance is to budget about **1K logic cells per tile**, so 32
tiles is about **32K cells**.

## The reference design does not fit, and why

The design this was cut from — the PRIZM ProtoEMU — is a complete
protocol emulator: a PicoRV32 CPU, 8 PIO engines, 24 GPIO, 4 timers,
64 KiB of SRAM and 32 KiB of boot ROM.

Measured, from its own synthesized netlist:

| | |
|---|---|
| standard cells | 11,152 |
| flip-flops | 5,953 (53 %) |
| tie cells | 2,475 |
| die | 2.72 × 2.60 mm = **7.07 mm²** |
| core | 2.20 × 2.08 mm = 4.58 mm² |
| SRAM macro area | **1.88 mm²** |

The SRAM macro alone is nearly twice the entire 8x4 tile allowance, and
the die is seven times over. That design was architected as a
standalone 130 nm ASIC with its own pad ring, its own power grid and
its own memory — not as a shuttle tile. It is a good design and the
wrong shape for this contest.

## What this design drops, and why

| Dropped | Why |
|---|---|
| the RV32IMC CPU | a CPU is a general-purpose processor; the engines are what make this a protocol emulator. The contest wants the protocol in the program, and the program is the engine's own instruction memory. A CPU would need its own program memory — which is the instruction memory, at 32 bits wide instead of 32. |
| the 64 KiB SRAM | 1.88 mm², more than the whole tile budget. It was there to hold the CPU's data. With no CPU there is nothing for it to hold. |
| the 32 KiB boot ROM | it existed to boot the CPU. |
| the NPU | it was an inference-SoC leftover, and it is dead weight in a protocol emulator. |
| the 54-pad ring | the TT shuttle supplies the pads. 24 digital pins, 8 in / 8 out / 8 bidirectional. |

## What it keeps, and what that costs

The engine bank and the side-set timing discipline — the parts that
actually make it a protocol emulator.

The instruction memory is a **register file**, not a ROM. A protocol
program is loaded into it after reset; a program that cannot be changed
after fabrication is not a general-purpose emulator.

```
4 engines × 64 words × 32 bits = 8,192 flip-flops
```

That is the dominant cost of the design, and it is what sets the tile
count. It is the same 8,192 flip-flops as the reference's eight engines
of 32 words — but in **four** engines of 64 words each, which is a
better trade:

- 64 words per engine means a UART transmitter fits in one engine with
  room for the start bit, the eight data bits and the stop bit, without
  a jump back to the top. The reference's 32 words means a UART
  transmit routine is a loop.
- Four engines instead of eight halves the engine logic — the decoder,
  the delay counters, the state registers — which is where the
  non-memory area goes.

The reference's non-memory cells are 11,152 − 5,953 = 5,199, of which
2,475 are tie cells and the rest are the CPU, the crossbar, the GPIO
and the NPU. This design's engine logic is a fraction of that.

## The pin budget

Twenty-four pins for everything, which is the tightest part of the
design.

```
15 protocol pins
  5 bidirectional   uio[4:0]   drive and sample -- the protocol bus
  4 sampled only    ui[7:4]    inputs the engine can watch
  6 driven only     uo[7:2]    outputs the engine can hold

 9 host pins
  1 write strobe    ui[0]
  3 address         ui[3:1]
  4 data            uio[7:4]   inout, one nibble per cycle
  1 ack             uo[0]
```

The host bus is the reason the data pins are a nibble at a time. A
32-bit host port would need 32 pins for data alone, and there are 24
pins for the entire chip.

The four data pins are shared with the protocol bus — the chip drives
them only while a read is in flight, and the host drives them the rest
of the time. That sharing is safe because a read and a protocol
transmission are not happening at the same time.

## The delay field is an area decision too

Sixteen bits of delay, on every instruction.

A narrower delay would be a smaller instruction word, but the
instruction word is fixed at 32 bits by the register file's width, so
there is nothing to gain by narrowing the delay and a great deal to
lose. Sixteen bits is free.

## What is measured and what is estimated

Stated plainly:

- **The cell counts above are measured** — 11,152 cells and 5,953
  flip-flops come from the reference design's synthesized netlist, not
  from an estimate.
- **This design's cell count is NOT yet measured.** It has not been
  synthesized. The 8,192 instruction-memory flip-flops are arithmetic
  on the design's parameters; the engine logic's contribution is not
  counted.
- **The tile count is a target, not a result.** 8x4 is what the
  competition allows and what this design is cut for. Whether it
  actually fits is answered by the synthesis and place-and-route, and
  by the Tiny Tapeout precheck.

The honest statement is: the design is sized to the budget by
construction and by arithmetic, and the precheck will confirm or
refute it.
