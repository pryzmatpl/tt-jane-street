# Clock-period consistency — one clock, one number

**Written:** 2026-12-28 15:15 UTC
**Status:** the clock is now a single source of truth. Every gate that
depends on it reads that number instead of a copy of it.

---

## 1. What was broken

The chip was re-timed from **17 ns (58.8 MHz)** to **25 ns (40 MHz)** to
close the slow corner. `src/config.json`'s `CLOCK_PERIOD` moved.

Three other numbers in the repository did **not** move with it, and each
one was wrong in a way that a reader would not notice:

| # | the number | where | what it was | what it should have been |
|---|---|---|---|---|
| 1 | the protocol bit periods | `programs/*.asm` | literals computed for 60 MHz | derived from the chip's clock |
| 2 | the project's declared clock | `info.yaml` `clock_hz` | 60 000 000 | 40 000 000 |
| 3 | the CI's frequency threshold | `.github/workflows/gds.yaml` | the literal `58.8` | derived from `CLOCK_PERIOD` |

### 1.1 The bit periods (the scoring one)

The delay is a count of **clock cycles**, so the rate a protocol runs at
is `clock / cycles`. The shipped constants were:

| file | symbol | cycles | rate at 60 MHz | rate at 40 MHz |
|---|---|---|---|---|
| `programs/uart.asm`, `programs/uart_tx.asm` | `uart_bit_period` | 6250 | 9600 baud | **6400 baud** |
| `programs/spi.asm`, `programs/spi_tx.asm` | `spi_bit_period` | 60 | 1 MHz | **666.7 kHz** |
| `programs/i2c.asm`, `programs/i2c_tx.asm` | `i2c_bit_period` | 600 | 100 kHz | **66.7 kHz** |

All three are exactly 2/3 of the rate they claim, because 40/60 = 2/3.

**66.7 kHz I2C is below the I2C fast-mode floor**, and the competition's
FAQ names *"I2C at 100 and 400 kHz"* as a target. This is a scoring item
and it was silently wrong.

The symptom in hardware would have been a protocol that simply ran at
the wrong speed — no error, no flag, just a bus that did not meet its
spec.

### 1.2 The declared clock

`info.yaml` declared `clock_hz: 60000000` while `src/config.json`
constrained the silicon to 40 MHz. The FAQ confirms the demo board runs
60 MHz, so the two numbers were both *true about different things* —
which is exactly why nobody reconciled them:

- the **board** supplies 60 MHz,
- the **silicon** is specified and timed at 40 MHz.

The chip has no internal divider and no fixed timing requirement, so
running the board faster is harmless *for the silicon*. It is **not**
harmless for the software: a program whose cycle counts assume 40 MHz
runs 1.5× faster on a 60 MHz board.

### 1.3 The CI threshold

The workflow failed the job when `fmax < 58.8` — the literal
`1000/17`, the clock period that was current when the line was written.
At 25 ns the measured fmax is **41.105 MHz**, which is *above* the
design's own 40 MHz constraint and *below* the stale 58.8. So the gate
would have **failed a design that meets its own constraint**, and read as
"the design fails" when it does not.

---

## 2. What it is now

### 2.1 The assembler reads the chip's own configuration

`tools/jas.py` reads `src/config.json`'s `CLOCK_PERIOD` and exposes it
as a built-in assembler symbol, `CLOCK_HZ`:

```
CLOCK_PERIOD = 25.0 ns  ->  CLOCK_HZ = 40 000 000
```

It lives on the `Assembler` object, so anything that embeds the
assembler — a test, a host tool — gets the same clock the command line
does. `--clock-hz` overrides it explicitly.

### 2.2 The programs derive their periods

`.equ` now takes an **expression** over the symbol table, so a bit
period is derived rather than written down:

```
.equ uart_bit_period, CLOCK_HZ / 9600
.equ uart_half_bit,   uart_bit_period / 2
.equ spi_bit_period,  CLOCK_HZ / 1000000
.equ i2c_bit_period,  CLOCK_HZ / 100000
```

The expression language is deliberately small: `+ - * /` and parentheses
over integer symbols and literals, with floor division. There is no
floating point anywhere in the assembler — the delay is a cycle count in
the silicon, and a fractional cycle is not a thing.

### 2.3 The measured rates

At the chip's 40 MHz:

| protocol | cycles per bit | actual rate | target |
|---|---|---|---|
| UART | 4166 | 9601.5 baud | 9600 baud ✅ |
| SPI | 40 | 1.000 MHz | 1 MHz ✅ |
| I2C | 400 | 100.0 kHz | 100 kHz ✅ |

Every one fits the **16-bit delay field** (65535 cycles), which is
checked by a test rather than assumed: at 40 MHz that ceiling is 1.6 ms,
which covers every serial rate.

### 2.4 `info.yaml` and the CI threshold

`info.yaml`'s `clock_hz` is now **40 000 000**, with the reasoning
recorded in the file itself: the board's 60 MHz is fine for the silicon,
but the *programs* are built for the clock the chip was timed for.

The CI gate now computes its threshold from `src/config.json`:

```python
period_ns = ...            # from src/config.json's CLOCK_PERIOD
required_mhz = 1000.0 / period_ns
...
if fmax < required_mhz: FAIL
```

Verified against the measured 25 ns artefacts:

```
  the design is timed at 25.0 ns = 40.0000 MHz
  timing__setup_vio__count__corner:nom_slow_1p08V_125C = 0
  timing__setup__ws__corner:nom_slow_1p08V_125C = 0.6721752233963078
  timing__clock__fmax__corner:nom_slow_1p08V_125C = 41.10519824151312
  PASS  the slow corner meets its 40.0000 MHz constraint
```

---

## 3. The tests that stop the drift

`test/test_jas.py` gained six tests:

| test | what it pins down |
|---|---|
| `test_the_clock_is_read_from_the_chips_own_configuration` | `CLOCK_HZ` **is** `1e9 / CLOCK_PERIOD` from `src/config.json` |
| `test_a_bit_period_can_be_derived_from_the_clock` | the expression evaluator, including precedence and parentheses |
| `test_the_expression_evaluator_refuses_nonsense` | division by zero, unbalanced parens, unknown symbols, trailing junk |
| `test_every_derived_bit_period_fits_in_the_delay_field` | every derived period is within the 16-bit delay field |
| `test_the_shipped_programs_use_the_derived_clock_not_a_literal` | **no shipped program carries a hard-coded bit period** |
| `test_the_shipped_programs_assemble_at_the_chips_clock` | each program assembles and the **assembled** delay is the derived one, at the rate the protocol asks for |

The fifth is the one that would have caught the original bug: it reads
every `programs/*.asm` and fails if any bit period is a bare literal.

**Result: 32 passed.**

---

## 4. What is NOT claimed

- This does not change the **silicon**. The RTL is byte-identical to the
  25 ns run's; only the software's view of the clock changed.
- The programs are built for **40 MHz**. On the 60 MHz demo board they
  run 1.5× faster than their nominal rates — the chip is *specified* for
  40 MHz, and the board should either be clocked at 40 MHz or the
  programs' cycle counts scaled by 1.5. This is stated rather than
  hidden, because it is a consequence of the silicon's timing closure,
  not a property of the protocol emulator.
- The `fmax` figure is `1/arrival` — the rate the design *could* run at,
  not the rate it was constrained to. It is **41.105 MHz** against a
  **40 MHz** constraint, with **0.672 ns** of setup slack.
