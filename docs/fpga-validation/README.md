# tt-jane-street FPGA protocol validation — run record

**Ticket:** JAISIU-5379 · **Run dir:** `runs/fpga-validation-20261230/`
· **Host:** `piotro` (board owner: ALINX AX7010, Zynq-7000 `xc7z010clg400-1`,
FT232H JTAG `0403:6014`) · **Date:** 2026-12-30

Every claim below is labelled **MEASURED** (file + command that produced it),
**ASSERTED** (design intent, not confirmed) or **OPEN** (not achieved).

---

## 1. What is proved, and on which layer

| layer | what it is | result |
|---|---|---|
| assembler | `tools/jas.py` instruction contract | **MEASURED** — 21/21 in `test/run_tests.py` after the alias fix below; `tools/check_asm_rtl.py` PASS on every field |
| RTL (simulation) | the SAME `src/pio.sv` + `src/project.sv` the die uses | **MEASURED** — 7/7 checked protocols PASS on Icarus; 3 SKIP (need two engines / host-driven) |
| FPGA fabric | the same RTL mapped to xc7z010 | **OPEN** — place & route does not converge; no `.fasm`, no `.bit`, board not loaded |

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
