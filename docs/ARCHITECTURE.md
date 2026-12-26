# The architecture

## What this chip is

A protocol emulator is a chip whose only job is to speak a serial
protocol, and to be able to speak a protocol it was never told about
when it was fabricated.

The obvious way to build one is to put a UART, an SPI controller and an
I2C controller in the silicon. That builds a chip that speaks exactly
three protocols, and no fourth can ever be added — the die is made.

This chip takes the opposite approach. The protocol lives in a
**program**, and the silicon is a small processor whose only
instructions are about reading pins, driving pins, and counting cycles.
The program is loaded after fabrication, so a new protocol is a new
program, not a new die.

That is the whole design. Everything below is detail.

## The instruction engine

The chip has four **PIO engines**. Each engine is a tiny state machine
with:

- a 64-word instruction memory (a register file, not a ROM — it is
  written over the host bus after reset),
- a program counter,
- an output shift register (OSR) and an input shift register (ISR),
- a delay counter,
- a side-set register — which pins the engine is currently driving and
  to what level.

Each engine executes one instruction per clock. It is deliberately
simple: there is no pipeline, no hazard logic, and no privilege
system. The value of the design is not that it is fast, it is that it
is **general**.

The four engines are independent and their side-sets are OR-ed onto the
shared pin bus, so two engines can hold different pins at different
levels at the same time. That is what lets one engine drive a clock
while another drives data.

## The instruction word

A 32-bit word.

```
  [31:24]  OPCODE    one-hot
  [23:8]   DELAY     16 bits
  [7:3]    PIN       5 bits
  [2]      LEVEL     1 bit
  [1]      COND      1 bit
  [0]      AUX       the next slot is an auxiliary word
```

The opcode is **one-hot** rather than binary. That makes the decoder a
set of comparisons against literals instead of a priority encoder, which
is shallower and cheaper in gates.

NOP is the exception: it is the all-zero word, not one-hot. An
instruction memory that has been reset — or that has never been
written — holds NOP, and an all-zero word is the one thing that can be
relied on to mean "do nothing" with no decoding logic at all.

### The delay is sixteen bits

The delay field is the timing primitive: a bit period is a number of
clock cycles, and a protocol's timing is a number in the program.

It is **sixteen bits** because anything less cannot express a real
baud rate. At 60 MHz, 9600 baud needs 6250 cycles per bit. Twelve bits
reaches 4095 — 14.6 kbaud. Six bits, which is what the reference
design this was cut from had, reaches 63 cycles: 1.1 MHz, and
unusable for any framed protocol.

Sixteen bits reaches 65535 cycles, which is 1094 µs at 60 MHz and
covers every baud rate a serial protocol uses.

### The auxiliary word

Which pins the engine drives, and to what level, is **not** in the
instruction word. It is a second word, fetched at the next slot.

That is because the side-set needs one bit per pin. With fourteen
protocol pins the mask is fifteen bits, and the side-set value is one
bit per pin as well — thirty bits, which does not fit in an instruction
word that also has to carry a sixteen-bit delay.

So the auxiliary word carries:

```
  [29:15]  SIDE_MASK   which pins the side-set applies to
  [14:0]   SIDE_VALUE  the level of each of those pins
```

and a jump uses the same second slot for its target instead:

```
  [5:0]    TARGET      the instruction index to jump to
```

The `AUX` bit says the next slot is an auxiliary word, and the engine's
program counter skips it. The program never has to think about it — the
assembler lays the words out.

This also fixes a real defect in the reference design, which had a
six-bit side-set mask against twenty-four protocol pins. It could name
only six of them, so a program that used pin 7 would have driven the
wrong pin, silently.

### The operations

| Operation | Effect |
|---|---|
| `NOP` | do nothing |
| `SET` | OSR ← the value in the auxiliary word |
| `IN` | ISR ← the pin's level |
| `OUT` | drive the masked pins to OSR bit 0, then OSR ← OSR << 1 |
| `PUSH` | OSR ← OSR << 1 |
| `POP` | OSR ← OSR >> 1 |
| `WAIT` | hold until the pin reaches the expected level |
| `JMP` | jump to the target, optionally conditioned on a pin |

`OUT` is the one operation that connects the OSR to the pins. It is
what makes a serial protocol work without a shifter in the hardware:
the program holds a byte in the OSR and issues eight `OUT`s, and each
one puts the next bit on the wire.

## The side-set is registered, not decoded

The side-set is **captured when the instruction executes** and held
until the next instruction executes. It is not decoded combinationally
from the instruction the program counter points at.

Two reasons, and the first is a bug this design had:

1. The program counter advances on the same clock edge the instruction
   executes. A combinational side-set decoded from `instr_mem[pc]`
   shows the *next* instruction's side-set from the cycle the current
   one executes. A UART transmitter built on that drives every bit one
   instruction late — and a protocol that is one instruction late is a
   protocol that does not work.

2. A protocol's line level is **held** for the bit period. A
   combinational side-set would present the side-set of whatever
   instruction the counter happens to reach, which during a delay is
   the next instruction, not the one that set the line.

So the side-set is a register, and holding it is what "a line level
is" means.

## The pin map

Fourteen protocol pins, in one flat vector, so a program's pin index is
a plain number.

| Range | Pins | What they are |
|---|---|---|
| 0–3 | `uio[3:0]` | the bidirectional protocol bus — drive and sample |
| 4–7 | `ui[7:4]` | the sampled-only protocol inputs |
| 8–13 | `uo[7:2]` | the driven-only protocol outputs |

The bidirectional pins come first, so the first four pin numbers — the
ones a one-wire protocol would use — are the ones that can both drive
and sample.

A pin index beyond the die reads zero. That is the honest behaviour: an
out-of-range pin is not a floating input.

## The host bus

The host loads programs and reads the engine's state. The TT shuttle
gives 24 digital pins for everything, so the host bus is narrow:

| Signal | Pin | Direction | Meaning |
|---|---|---|---|
| `HOST_WE` | `ui[0]` | in | write strobe |
| `HOST_A0..2` | `ui[3:1]` | in | the window register (4 bits, see below) |
| `HOST_D0..3` | `uio[7:4]` | inout | the data, one nibble per cycle |
| `HOST_ACK` | `uo[0]` | out | the write was accepted |
| `HOST_RVALID` | `uo[1]` | out | the read data is valid |

A 32-bit host port would be nicer, but the shuttle does not have one.
A word is 32 bits and the data bus is 4 bits wide, so a write is
**eight** nibble cycles, least significant nibble first, and then
`HOST_WE` for one cycle to commit. The chip latches the nibbles as they
arrive and commits the whole word on the strobe.

There is no host clock. The host is a slow microcontroller talking to a
fast chip, and the `HOST_ACK` / `HOST_RVALID` handshake is what makes
that safe.

### The register map

Four address bits cannot address a 64-word instruction memory plus the
engine registers, so the host bus does not carry an offset at all. It
carries a **window register**, and the chip keeps two registers of its
own that the window points through:

- which engine the window is showing (`ENGINE`), and
- which instruction word the loader is aiming at (`INSTR_ADDR`).

| Window | Register | Meaning |
|---|---|---|
| 0 | PC | the program counter |
| 1 | OSR | the output shift register |
| 2 | ISR | the input shift register |
| 3 | DELAY | the delay counter |
| 4 | PIN_MAP | the pin the engine samples |
| 5 | ENABLE | the engine's enable bit |
| 6 | IRQ_FLAG | the engine's interrupt flag |
| 7 | PIN_OUT | the pins the engine drives, read-only |
| 8 | ENGINE | which engine the window is showing |
| 9 | INSTR_ADDR | which instruction word INSTR_DATA writes |
| A | INSTR_DATA | the instruction word itself, write-only |

Loading a program is therefore: set window 8 to the engine, then for
each word write the index to window 9 and the word to window A, then
write 1 to window 5.

The window is latched with the write and the commit happens on the
following cycle, so the host may present the next transfer's address
immediately after the strobe.

### Reading

There is no read strobe. "No write" cannot mean "read", because every
idle cycle would look like a read and the chip would present data
forever. So the host **reads by writing** the window register it wants,
and the chip answers one cycle later with `HOST_RVALID` high. The one
exception is `INSTR_DATA`, which is write-only and gets no answer.

## Reset

An ASIC's flops do not start at zero, so every piece of state is reset
explicitly by `rst_n`.

The instruction memory is reset to NOP. This matters: an engine that
is enabled before its program is loaded must execute *nothing* rather
than execute undefined instructions. Leaving the memory undefined is a
real bug with a subtle symptom — the delay counter becomes X, an X in a
comparison does not take either branch predictably, the program counter
runs away, and the side-set never comes up. A program counter that runs
to 15 no matter what the program says is the signature of an
uninitialised instruction memory.

Disabling an engine clears its delay, and writing the program counter
restarts the program and clears the delay too — a program started at a
new address must not spend its first cycles finishing the delay of the
instruction it was in when it was stopped.

## Why four engines

Four is what fits.

The instruction memory is a register file: 64 words × 32 bits = 2048
flip-flops per engine, and 8192 for four engines. At roughly a flip-flop
and a gate per bit in a 130 nm standard cell library, that is the
dominant cost of the design, and it is what sets the tile count.

See [AREA-BUDGET.md](AREA-BUDGET.md) for the measured numbers.

Four is also enough to be useful: one engine can generate a clock while
another drives data, one can generate a clock while another samples the
response, and a third can run a watchdog or a timeout.
