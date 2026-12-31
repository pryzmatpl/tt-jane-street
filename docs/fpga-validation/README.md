# tt-jane-street FPGA protocol validation — run record

**Ticket:** JAISIU-5379 · **Run dir:** `runs/fpga-validation-20261230/`
· **Host:** `piotro` (board owner: ALINX AX7010, Zynq-7000 `xc7z010clg400-1`,
FT232H JTAG `0403:6014`) · **Date:** 2026-12-30 · **updated 2026-12-31**

Every claim below is labelled **MEASURED** (file + command that produced it),
**ASSERTED** (design intent, not confirmed) or **OPEN** (not achieved).

---

## 0. Update — 2026-12-31: the bitstream landed; the property test did not

The bitstream that section 4 says was OPEN **now exists and loads onto
the board.** What is still open is the last step.

| step | state | evidence |
|---|---|---|
| place & route (`route11`) | **MEASURED — converged** | `fpga/build/route11/`; `jane-route11-logs/route11-nextpnr.log`: `Info: Program finished normally.` |
| `.fasm` | **MEASURED** — 14 847 461 B | `fpga/build/route11/jane.fasm` |
| `.bit` | **MEASURED** — 2 083 907 B | `fpga/build/route11/jane.bit` |
| timing | **MEASURED — PASS at 50 MHz** | `report.json`: `u_bridge.clk` 51.3532 MHz, `bscan_drck` 341.2969 MHz |
| router | **MEASURED — converged, overused 0** | overused series `2 2 2 2 1 1 1 0`, `DIVERGING=no` |
| board detect | **MEASURED — PASS** | `openFPGALoader -c digilent_hs2 --detect` → `0x4ba00477` (ARM A9), `0x3722093` (Zynq xc7z010) |
| **bitstream load** | **MEASURED — PASS** | `Load SRAM: [====] 100.00%` → `Done` → `Shift IR 35` |
| **two-program property test** | **OPEN — FAILS to discriminate** | both duty cycles 0.000, difference 0.000, threshold 0.20 |

The router settings that finally converged, after `route5` froze at
`iter=99 overused=12930` and `route9` diverged at 217 % of its best
wirelength:

```
--router router2 --placer sa --threads 16 --freq 50
--router2-cong-mult 0.1 --router2-bb-budget --router2-bb-expand-max 3
```

### The property test, and why it fails

The test itself is set up correctly — this is not a broken harness:

- **Both programs assemble** with this repository's own assembler
  (`tools/jas.py`), 8 words each, and they differ **only** in the delay
  fields: `progA.hex` has `0x00000300`, `progB.hex` has `0x00000700`.
  Same side-set, same loop, same pin. The field under test is isolated.
- **Both programs load**: `loaded 8 words into engine 0`.
- **64 samples are taken** for each, on the protocol pin.

The result is:

```
program A: 0/64 samples high, duty cycle 0.000
program B: 0/64 samples high, duty cycle 0.000
difference = 0.000 (threshold 0.20)
RESULT: FAIL
```

Every sample is `0` — and so is every register. Reading back a register
that was just written returns `0x00000000`:

```
$ jane_jtag write 0x5 0x1     -> wrote 0x00000001 to window 0x5
$ jane_jtag read  0x5         -> 0x00000000
```

Meanwhile the TAP itself is alive — `jane_jtag idcode` returns
`first device idcode = 0x13722093`, which is the Zynq's idcode. So the
break is between the TAP and the chip's registers, not in the JTAG
transport and not in the programs.

### The leading hypothesis: the reset floats

`rst_n` is on **PL_KEY1**, board pin **N15**, and `fpga/synth/jane.xdc`
constrains only `PACKAGE_PIN` and `IOSTANDARD` for it:

```
set_property PACKAGE_PIN N15 [get_ports rst_n]
set_property IOSTANDARD LVCMOS33 [get_ports rst_n]
```

There is **no pull-up**. PL_KEY1 is a pushbutton, and an unpressed
pushbutton pin with no pull is left floating. `rst_n` is **active low**,
so a floating reset reads as *asserted* — which would hold the entire
chip in reset and make every register read zero while leaving the JTAG
TAP completely untouched. That is exactly the observed symptom.

**Fix applied:** `set_property PULLUP true [get_ports rst_n]` has been
added to `fpga/synth/jane.xdc`, and the design has been rebuilt and
re-routed with it. The outcome of that rebuild is recorded in
§7 below.

**This gate remains OPEN.** The bitstream builds and it loads; the chip
does not yet run.

---

## 1. What is proved, and on which layer

| layer | what it is | result |
|---|---|---|
| assembler | `tools/jas.py` instruction contract | **MEASURED** — 21/21 in `test/run_tests.py` after the alias fix below; `tools/check_asm_rtl.py` PASS on every field |
| RTL (simulation) | the SAME `src/pio.sv` + `src/project.sv` the die uses | **MEASURED** — 7/7 checked protocols PASS on Icarus; 3 SKIP (need two engines / host-driven) |
| FPGA fabric | the same RTL mapped to xc7z010 | **PARTIAL** — the bitstream builds and loads; the two-program property test is **OPEN** (see §0) |

The FPGA layer says nothing about the 130 nm die, and the die result says
nothing about the board (unchanged from `fpga/docs/IR.md` §0).

---

## 2. Protocol suite — MEASURED (RTL, Icarus)

`tools/check_protocols_on_rtl.py` on the repository's own RTL, in the
CI image (`ghcr.io/librelane/librelane:3.1.0rc1`, Icarus 13.0):

```
$ iverilog -g2012 -o runs/fpga-validation-20261230/tb_protocol_dump.vvp \
    src/project.sv src/pio.sv test/tb_protocol_dump.v
$ python3 tools/check_protocols_on_rtl.py \
    --vvp-path runs/fpga-validation-20261230/tb_protocol_dump.vvp
PASS  UART 8N1 (uart_tx.asm) -- a UART receiver read 0x41 (stop bit 1); expected 0x41
PASS  SPI mode 0 (spi_pair.asm) -- the byte came out MSB first; the clock's period is 40 cycles
PASS  I2C 100 kHz (i2c_pair.asm) -- SCL period 400 cycles = 100 kHz
PASS  Modbus RTU (modbus.asm) -- byte 0x5a read back; gap 160389 cycles
PASS  CAN 500 kbit/s (can.asm) -- the start of frame is dominant; the first gaps are []
PASS  Manchester biphase (manchester.asm) -- transitions evenly spaced 20 cycles apart
PASS  PWM (pwm.asm) -- high 10002 cycles, period 40005 cycles
SKIP  one-wire 16 kbit/s (onewire.asm) -- needs a two-engine or a host-driven check
SKIP  LIN 19200 baud (lin.asm) -- needs a two-engine or a host-driven check
SKIP  JTAG boundary scan (jtag.asm) -- needs a two-engine or a host-driven check

every protocol checked on the RTL
```

Log: `docs/fpga-validation/protocols-on-rtl.log` (verbatim).

## 3. Assembler suite — MEASURED

`python3 test/run_tests.py`: **21/21**. Before the alias fix below it was
20/21 — the pure-Python suite still asserted the pre-`c82af34` pin map
(`SCLK == TX0`); `test/test_jas.py` had already been corrected in
`e058dad`. Fixed in `test/run_tests.py` to the same mapping:
**DATA = TX0 (pin 0), CLOCK = TX1 (pin 1)** — the engine's OUT writes the
level into side-set bit 0 only, so a data bit can only land on pin 0.
`tools/check_asm_rtl.py`: PASS on all 13 assertions.

Log: `docs/fpga-validation/assembler-suite-pre-fix.log`.

## 4. Bitstream — OPEN (attempted 2026-12-30)

Step 1 synthesis is done and on disk (2026-12-28 17:10):
`fpga/build/jane.json` (30 542 408 B), `jane_synth.v` (6 670 766 B),
`jane_jtag`.

Step 2 `nextpnr-xilinx` with the IR's command
(`--device xc7z010clg400-1 --freq 50 --threads 4 --placer sa --router router2
--router2-cong-mult 0.25`), launched on `piotro` into `fpga/build/route6/`,
**exits without a message after ~5–8 min** (router loop frozen at `iter≈250`,
no `jane.fasm`, no `report.json`, log has no `ERROR`). `route5` previously
froze at `iter=99 overused=12930`.

Observation from the host: 110 GiB RAM total, 24 cores; the nextpnr process
peaks around 260 MB RSS (`ps`) — the process disappears silently, which is
the same symptom `fpga/README.md` records for `--threads 16` ("dies part
way through routing with no error message"). Not yet root-caused.

**Next step**: re-run with a fresh `--placer heap` route and `--threads 1`
to separate the router from the thread count and capture the exit status.
The bitstream and load steps (IR §4 steps 2–5) stay OPEN until a `.fasm` lands.

## 5. Reproduce

```bash
# 1) assembler + assembler-vs-RTL contract (no simulator)
python3 test/run_tests.py
python3 tools/check_asm_rtl.py

# 2) protocol vectors on the RTL (Icarus, no board; CI image)
docker run --rm --entrypoint sh -v "$PWD:/w" -w /w \
  ghcr.io/librelane/librelane:3.1.0rc1 -c '
  iverilog -g2012 -o runs/fpga-validation-20261230/tb_protocol_dump.vvp \
    src/project.sv src/pio.sv test/tb_protocol_dump.v &&
  python3 tools/check_protocols_on_rtl.py \
    --vvp-path runs/fpga-validation-20261230/tb_protocol_dump.vvp'

# 3) bitstream steps on the host (piotro, oxc7 toolchain in ~/jtag-work/oxc7)
bash tools/fpga-validation/run_validation.sh route6   # nextpnr -> route6/jane.fasm
bash tools/fpga-validation/run_validation.sh frames   # fasm2frames + xc7frames2bit
bash tools/fpga-validation/run_validation.sh load     # openFPGALoader + chain readback
bash tools/fpga-validation/run_validation.sh simulate # same as step 2
```

`route6` currently exits silently before writing `jane.fasm` (§4) — the
wrapper records the exit code in `runs/fpga-validation-20261230/route6-nextpnr.log`.

## 6. Pin / clock / reset (MEASURED, `fpga/synth/jane.xdc`)

| role | port | pin |
|---|---|---|
| clock 50 MHz (20.000 ns) | `clk` | U18 |
| reset, active low | `rst_n` | N15 |
| LED bank | `proto_bidir_o[0..3]` | M14 M15 H20 J19 |
| read-back (placeholder) | `proto_bidir_i[0..3]` | E17 F16 F17 G15 |
| driven-only | `proto_out_o[0..5]` | F20 F19 E18 E19 G19 K19 |
| switches | `proto_sample_i[0..3]` | D19 D18 D20 G20 |

All `LVCMOS33`. Load command (IR §4 step 5):
`openFPGALoader -c digilent_hs2 --detect` then
`openFPGALoader -c digilent_hs2 -b zybo_z7_10 fpga/build/route6/jane.bit`.
