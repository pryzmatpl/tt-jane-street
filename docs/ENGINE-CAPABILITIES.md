# What the engine can and cannot do

This is the architectural companion to the ten example protocols. It
records what the PIO engine's instruction set actually permits, because
every program in `programs/` is a direct consequence of the rules
below, and because several of the rules are not visible anywhere else
in the repository.

Everything here was **measured**, not inferred. The measurements come
from `tools/engine.py`, which is a cycle-accurate model of one engine
written from `src/pio.sv`, and from `test/test_protocols.py` and
`test/test_protocol_examples.py`, which decode the wire.

---

## 1. The five rules that decide every program

### 1.1 OUT can only put a level on pin 0

`src/pio.sv`, for `OP_OUT`:

```systemverilog
applied_side_val = '0;
applied_side_val[0] = osr[0];
```

The OUT sets the side-set's **mask** from its auxiliary word, but the
**level** lands in side-set bit 0 and nowhere else. So:

| what the program says | what happens |
|---|---|
| `out tx0` | pin 0 is driven to the OSR's bit 0 |
| `out tx1` | pin 1 is driven **low for every bit** |

**Consequence:** a protocol's *data line must be pin 0*.

This is a property of the silicon, not a bug in a program, and it is
the first thing `tools/engine.py`'s `KNOWN_GAPS` names.

### 1.2 A side-set replaces the whole side-set

The side-set instruction sets the mask **and** the value, so naming a
second pin drops the first one's mask:

```systemverilog
out tx0        ; mask = {pin 0}, level = the data bit
side tx1, 1    ; mask = {pin 1}, level = 1   -- pin 0 is GONE
```

The side-set's value is a single literal applied to every pin it
names, so it cannot give two pins independent levels either.

**Consequence:** within one engine, a data line and a clock line with
independent levels cannot both be driven.

### 1.3 The four engines' side-sets are OR-ed together

`src/pio.sv`:

```systemverilog
pin_out_int = pin_out_int | (side_val_rd[e] & side_mask_rd[e]);
pin_oe_int  = pin_oe_int  | side_mask_rd[e];
```

**This is the chip's answer to 1.1 and 1.2.** A protocol that needs two
independent lines uses **two engines**: engine 0 drives the data line
and engine 1 drives the clock line, and the shared pin bus carries
both.

That is what the four engines are *for* — not four independent
protocols, but four independent **lines**. It is the same reason a real
SPI controller has a shifter and a clock generator rather than one
state machine.

`programs/spi_pair.asm` and `programs/i2c_pair.asm` are the worked
examples, and `tools/engine.py`'s `EngineBank` models the OR-bus so
they can be tested.

### 1.4 The OUT/POP shift arithmetic

| instruction | effect on the OSR | effect on a pin |
|---|---|---|
| `out tx0` | `osr <<= 1` | drives pin 0 to the **old** bit 0 |
| `pop` | `osr >>= 1` | none |
| `push` | `osr <<= 1` | none |
| `set` | `osr = value & 0x7F` | none |

`out` **both** puts the bit on the wire **and** shifts. So `out`
followed by one `pop` is the identity on the OSR: the net movement per
bit is **zero**, and the program transmits **one bit, eight times**.

This is the bug that was in `programs/uart_tx.asm` and in the first
version of `programs/modbus.asm`. The correct sequence is:

```
out tx0     ; drive bit k, osr <<= 1  (bit k now at position 1)
pop         ; osr >>= 1                (bit k back at position 0)
pop         ; osr >>= 1                (bit k+1 now at position 0)
```

— two pops, so that one bit reaches the wire per iteration.

**Which byte goes in the OSR depends on the program**, because it
depends on whether the data bits are driven by `out` or shifted out by
`pop`:

| program | data driven by | OSR holds | wire order |
|---|---|---|---|
| `uart_tx.asm` | `pop` | the byte **as-is** | LSB first |
| `spi_pair.asm` | `out` | the byte **reversed** | LSB first (SPI is MSB first, so the reversal puts bit 7 on the wire first) |
| `modbus.asm` | `out` | the byte **reversed** | LSB first |

### 1.5 The cycle cost is exact

Measured, not derived:

| thing | cost |
|---|---|
| any instruction | **1 cycle** |
| `delay N` | **N + 1 cycles** (its own cycle plus N hold cycles) |
| a jump | **1 cycle**, in 2 instruction slots |
| an instruction with an auxiliary word | 1 cycle, in 2 slots |

So the loop

```asm
side tx0, 1
delay N
side tx0, 0
delay M
jmp loop
```

takes `N + M + 5` cycles, and its two phases last `N + 2` and `M + 3`.

**Two consequences that cost real time:**

* **The phases of a Manchester bit cannot be equal with one constant.**
  `N + 2 = M + 3` needs `N = M + 1`. The first version of
  `programs/manchester.asm` used one delay for both, and the
  transitions drifted a cycle per bit.

* **A paired program's two halves must have the same instruction
  count**, or their periods have different parity and can never be
  made equal by any choice of delay. `programs/spi_pair.asm`'s clock
  half therefore carries a deliberate **parity NOP**.

---

## 2. What the engine cannot do

### 2.1 There is no XOR, no ADD and no COMPARE

This is the most consequential finding of the exercise.

A CRC-16 is *defined* in terms of XOR:

```
crc = (crc >> 1) ^ (0xA001 if crc & 1 else 0)
```

The instruction set has no XOR, no ADD, no SUBTRACT and no COMPARE. It
has: a bit you can shift, a pin you can drive to a literal, a pin you
can read, and a branch on a pin's level.

The XOR *can* be faked on a pin — drive a bit, read it back, branch on
it — but the **result** has to live somewhere, and the accumulator is
the OSR, which has no way to take an XOR into itself. So a CRC-16
would have to be computed by the **host**, bit by bit, which makes the
CRC the host's job rather than the chip's.

**Therefore:** `programs/modbus.asm` and `programs/can.asm` ship their
frames and **name the limit in the file**. A protocol emulator that
quietly shipped a wrong CRC would be worse than one that says so.

This is the kind of limit that changes what the silicon should be. A
single XOR instruction — or a second accumulator the OSR could be
XORed into — would turn the chip from "a protocol emulator for the
protocols that need no arithmetic" into "a protocol emulator".

### 2.2 There is no counter

No register counts down, and no conditional jump tests a count. So
"eight times" has to be either written out or reloaded by the host.

Eight unrolled bits cost 8 × 5 = 40 instruction slots. The whole
Modbus frame — start bit, eight bits, stop bit, frame gap — is 51
slots against the engine's 64, so it fits, but barely.

### 2.3 `set` loads only seven bits

`SET` writes `side_val_now[6:0]` into the OSR. The OSR is 32 bits wide
in the register file but the instruction only reaches bit 6. So a
program cannot seed an 8-bit value from a constant; the host has to
write the OSR over the host bus.

This is why `programs/modbus.asm` has no `set` at all, and why its
first version was wrong: a `set 0x01` for the slave address
**overwrote the byte the host had loaded**, so every frame carried the
address and nothing else.

### 2.4 The ISR is one bit, and `in` does not shift

`in` overwrites the ISR with the sampled level. There is no shift-in.
For a serial link this is exactly right — JTAG shifts one bit at a
time — but it means a program cannot assemble a received byte by
itself. The host reads the ISR once per bit.

---

## 3. Two things the hardware gives you for free

### 3.1 The fifteenth pin releases an open-drain bus

The side-set's mask is **15** bits wide and the chip has **14** pins,
so `src/pio.sv` drops mask bit 14:

```systemverilog
localparam [31:0] PIN_MASK_W = (MASK_W < PIN_W) ? MASK_W : PIN_W;
```

Naming pin 14 therefore sets a mask bit that drives **nothing** — and
that is exactly how a program **releases** a line.

The RTL says so itself: *"a program that names a fifteenth drives
nothing, which is the same as not naming one at all."*

```asm
side release, 1    ; release the bus -- the pull-up wins
side TX0, 0        ; pull the line down
```

I2C and one-wire both need this, and it is the first use of the
fifteenth pin in the repository.

### 3.2 The side-set is registered, not combinational

The side-set's value is **captured** when the instruction executes, so
a pin shows the value of the instruction that ran last — not the value
of the next one.

This is what makes JTAG possible. TDO has to show the value that was
on TDI *before* the clock edge; a combinational side-set would show
the next instruction's value from the cycle the current one executes,
and JTAG would drive every bit one cycle late — a protocol that does
not work at all.

---

## 4. The ten example protocols

Each one is proven by a receiver that reads the wire. The receivers
are written from the protocol specifications, not from the programs, so
a program and its test cannot agree on a mistake.

| # | protocol | program | what makes it interesting |
|---|---|---|---|
| 1 | UART 8N1 | `uart_tx.asm` | the `out`/`pop` arithmetic; LSB first |
| 2 | SPI mode 0 | `spi_pair.asm` | **two engines** — data and clock |
| 3 | I2C 100 kHz | `i2c_pair.asm` | **two engines**, and an open-drain bus |
| 4 | one-wire 16 kbit/s | `onewire.asm` | clockless; the slave's response is timed |
| 5 | Modbus RTU | `modbus.asm` | framed, with a **3.5-character gap** |
| 6 | CAN 500 kbit/s | `can.asm` | the protocol *is* the physics |
| 7 | LIN 19200 baud | `lin.asm` | **the host supplies the clock** |
| 8 | JTAG boundary scan | `jtag.asm` | the registered side-set |
| 9 | Manchester biphase | `manchester.asm` | the clock *is* the data |
| 10 | PWM | `pwm.asm` | a number in a duty cycle |

### The two that show the chip's shape best

**LIN** is the inverse of SPI. In SPI the *chip* generates the clock;
in LIN the *host* does. So a LIN program here cannot be a master at
all — it is the **slave**, waiting on the host's clock edge with a
`wait`. The same silicon is a master in one protocol and a slave in
another, and only the program differs.

**Manchester** is the clearest case of the chip's central claim: a
protocol in which there is no "high" and no "low" in the data at all —
every bit is a *transition*, and the direction is the value. The clock
is in the data. A protocol that does not exist in the silicon becomes
two side-sets and a delay.

---

## 5. The delay field is 16 bits, and that has consequences

The delay is 16 bits wide because 6 bits could not express a baud rate
at all — 9600 baud at 60 MHz is 6250 cycles.

16 bits is enough for a **bit period** and not enough for a
**3.5-character Modbus gap** at 9600 baud:

```
uart_bit_period = 40 000 000 / 9600    =  4 166 cycles
char_time      = 11 * uart_bit_period  = 45 826 cycles
frame_gap      = 3.5 * char_time       = 160 391 cycles   > 65 535
```

So the gap is emitted as **three delays of a third of it each**. That
is not a workaround — it is a fact about the design, and a program that
needed the gap in one delay would have to change the hardware.

---

## 6. The FPGA test proves the wrong thing

`fpga/validate.sh` runs the chip on real hardware — the Jane Street
design's RTL on a Zynq-7000 board — and its test is:

> Load PROGRAM A into engine 0, enable it, sample the protocol pin.
> Load PROGRAM B into engine 0, enable it, sample the same pin.
> **Compare the two waveforms.**

and the comparison is on the **duty cycle**: program A holds the pin
low for 3 cycles and high for 7, program B swaps them, and the two
duty cycles must differ by at least 0.20.

That is a real test of the design's central claim — that the protocol
lives in the *program* and not in the silicon — and it is worth having.
But it cannot catch a program that is **wrong**, only a chip that is
**hardwired**:

* a UART program that transmits one bit eight times produces a
  perfectly good duty cycle, and the test passes;
* a program whose data never reaches the wire produces a duty cycle of
  0 or 1, and the test passes;
* a program with the wrong bit order produces a duty cycle that is
  indistinguishable from the right one, and the test passes.

The UART program in this repository transmitted `0xFF` for every byte
whose bit 0 was 1 **and the FPGA test would have passed it**.

So the FPGA test and the protocol tests answer different questions, and
both are needed:

| test | question |
|---|---|
| `fpga/validate.sh` | is the protocol in the PROGRAM rather than in the silicon? |
| `test/test_protocols.py` | does the program speak its protocol? |
| `tools/check_engine_capabilities.py` | does the silicon still do what the document says? |

## 7. How to check any of this yourself

```bash
cd tt-jane-street

python3 test/test_protocols.py          # the ISA rules, UART, SPI pair
python3 test/test_protocol_examples.py  # the ten, each decoded
python3 tools/tune_pair.py programs/spi_pair.asm   # measure a pair
```

`tools/tune_pair.py` measures a paired program's two halves' periods
and the phase between the data change and the clock edge, so an edit
that changes one half's instruction count cannot silently
desynchronise them.
