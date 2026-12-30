# FPGA protocol validation — setup, commands, results

Unit: synthesize `b316d39d` (plan f84d62b3) · Ticket JAISIU-5379 · Target: ALINX AX7010 (`xc7z010clg400-1`), FT232H JTAG (`0403:6014`) on host `piotro` (reachable from the gateway as `host.docker.internal` via `~/.ssh/jaisiu_host_ed25519`).

## What is proven at which layer

| layer | artefact | status |
|---|---|---|
| assembler/spec (no simulator) | `python3 test/run_tests.py` (21), `test/test_protocols.py` (18), `test/test_protocol_examples.py`, `tools/check_asm_rtl.py` | **PASS — measured 2026-12-30** |
| real RTL, Icarus vvp | `tools/check_protocols_on_rtl.py` on `src/project.sv` + `src/pio.sv` via `test/tb_protocol_dump.v` | **7 PASS / 3 SKIP (need a second engine or host-driven check) — measured 2026-12-30** |
| FPGA fabric | `fpga/build/route6/jane.fasm` → `jane.bit` → board | **OPEN — no `.fasm`/`.bit`; nextpnr route6 was killed mid-route** |

A pass at one layer says nothing about the others. Nothing here is a claim about the 130 nm die.

## Commands (reproducible)

The board and the simulator live on host `piotro`; the gateway has no simulator and no USB.

### 1. Protocol suite, model layer (gateway, no tools needed)

```bash
cd tt-jane-street
python3 test/run_tests.py              # 21/21 pass
python3 test/test_protocols.py         # 18/18 pass
python3 test/test_protocol_examples.py
python3 tools/check_asm_rtl.py         # assembler <-> RTL field agreement
```

### 2. Protocol suite on the RTL (Icarus; host oss-cad-suite or the librelane image)

```bash
# on piotro, oss-cad-suite at ~/jtag-work/oss/oss-cad-suite
export PATH=$HOME/jtag-work/oss/oss-cad-suite/bin:$PATH
iverilog -g2012 -o runs/tb_protocol_dump.vvp src/project.sv src/pio.sv test/tb_protocol_dump.v
python3 tools/check_protocols_on_rtl.py --vvp-path runs/tb_protocol_dump.vvp
```

### 3. Bitstream (host `piotro`, openXC7 at `~/jtag-work/oxc7`)

```bash
bash runs/fpga-validation-20261230/run_validation.sh route6   # nextpnr -> route6/{jane.fasm,report.json}
bash runs/fpga-validation-20261230/run_validation.sh frames   # fasm2frames + xc7frames2bit -> route6/jane.bit
bash runs/fpga-validation-20261230/run_validation.sh load     # openFPGALoader detect + load, chain readback
```

The repository's own wrappers are reused by name: `fpga/build.sh` (synth → `build/jane.json`),
`fpga/finish-fpga.sh <fasm_dir>` (frames → bit → load → progA/B duty-cycle decision,
threshold 0.20), `fpga/await-fpga.sh`.

### 4. Pin / clock / reset contract

From `fpga/synth/jane.xdc` (all `LVCMOS33`; every port listed explicitly, no `[*]` globs):

| role | port | pin |
|---|---|---|
| 50 MHz clock (20.000 ns) | `clk` | U18 |
| active-low reset | `rst_n` | N15 |
| LED bank | `proto_bidir_o[0..3]` | M14 M15 H20 J19 |
| read-back (placeholder) | `proto_bidir_i[0..3]` | E17 F16 F17 G15 |
| driven-only | `proto_out_o[0..5]` | F20 F19 E18 E19 G19 K19 |
| switches | `proto_sample_i[0..3]` | D19 D18 D20 G20 |

## Results measured 2026-12-30

Saved verbatim alongside this file:

- `protocols-on-rtl.log` — 7 PASS (UART 8N1, SPI mode 0, I2C 100 kHz, Modbus RTU, CAN 500 kbit/s, Manchester, PWM), 3 SKIP (one-wire, LIN, JTAG — two-engine or host-driven), "every protocol checked on the RTL", exit 0.
- `assembler-suite-pre-fix.log` — the pre-fix `test/run_tests.py` transcript (20/21, stale alias assertion); fixed in the same unit and now 21/21.

## Named gaps (not silently omitted)

- **route6 did not finish.** The launch was killed (`NEXTPNR_EXIT=143`) while the SA placer was at
  iteration ~245; `fpga/build/route6/` holds only `run.sh`, and no `jane.fasm`, `report.json`
  or `jane.bit` exists anywhere. Prior attempts route2/3/4/5 all end mid-loop with overused
  11 651 / 7 109 / 30 107 / 12 930. `jane.json` (30 542 408 B) and `jane_synth.v` (6 670 766 B)
  are present from 2026-12-28 17:10.
- **Board load not run in this unit**: it needs a bitstream. The chain was read back on an
  earlier pass (idcode `0x4ba00477`, `0x3722093`); the FT232H is present on USB bus 005.
- **`fpga/docs/IR.md` §11 still points at the superseded `~/workspace/fpga-jane-street` tree**;
  the live tree is `tt-jane-street/fpga`.
- **10 `programs/*.asm` vectors are model+RTL-sim tested, not board-tested**; only
  `progA.asm`/`progB.asm` exist as FPGA vectors.

## Next action

Re-launch route6 detached on `piotro` (placer `sa`, router `router2`,
`--router2-cong-mult 0.25`, `--threads 4`, `--freq 50`) and let it run to completion; it writes
`fpga/build/route6/jane.fasm` only at the end. Then `frames` → `load` → `finish-fpga.sh` for the
duty-cycle decision. AC1 (bitstream built **and loaded**) stays open until `jane.bit` exists and a
load transcript shows the chain readback.

---

## Route6 relaunch, 2026-12-30 (detached recipe)

The nextpnr run must outlive the ssh session.  `timeout`/foreground kills it with 143; use
`setsid nohup` on the host and then poll:

```bash
ssh -i ~/.ssh/jaisiu_host_ed25519 piotro@host.docker.internal '
  cd ~/jtag-work/oxc7 && setsid nohup ./bin/nextpnr-xilinx \
    --json ~/.jaisiu/workspace/tt-jane-street/fpga/build/jane.json \
    --top jane_top_x --device xc7z010clg400-1 \
    -o xdc=~/.jaisiu/workspace/tt-jane-street/fpga/synth/jane.xdc \
    -o fasm=~/.jaisiu/workspace/tt-jane-street/fpga/build/route6/jane.fasm \
    --report ~/.jaisiu/workspace/tt-jane-street/fpga/build/route6/report.json \
    --freq 50 --threads 4 --placer sa --router router2 --router2-cong-mult 0.25 \
    > ~/jane-route6-logs/route6-nextpnr.log 2>&1 < /dev/null &'

# poll: grep the log for "Max frequency" / "iter=" and test for route6/jane.fasm
```

The log goes to `~/jane-route6-logs/route6-nextpnr.log` (not the repo) because nextpnr writes
`jane.fasm` only at the end; `fpga/await-fpga.sh` polls for it.
