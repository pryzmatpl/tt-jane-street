# ENDGAME — Jane Street protocol emulator ASIC competition

Sources: https://blog.janestreet.com/protocol-emulator-asic-competition/ (fetched 2026-12-27)
and the operator constraint recorded 2026-12-27: "must: win jane street", "must: be green".

## The deadline

**11:59pm AoE, 2027-01-18.** As of 2026-12-27 that is 22 days.

## What the FAQ requires (submission bar)

| requirement | state / where |
|---|---|
| Open-source public repo with **RTL, tests and a passing GDS/precheck** | CI `gds -> precheck`; **precheck has never run** because `needs: gds` skipped it while timing fails |
| Documentation of architecture and instruction set | `docs/ARCHITECTURE.md` |
| Assembler / toolchain with example programs | `tools/jas.py`, `programs/*.asm` |
| Write-up of the verification approach | `docs/VERIFICATION.md` |
| Gate-level simulation (strongly recommended) | `test/run_gate_level_sim.sh`, passes on the post-synthesis netlist |
| Process: IHP 130nm CMOS5L via Tiny Tapeout, tile size 8x4 | `info.yaml` `tiles: "8x4"` |
| Max area: 8x4 tiles; smaller allowed but winners take a full 8x4 slot — **favour designs that make the most of the area** | 8x4 used, die 1724 × 711 µm, 1.225 mm² |
| Open source | yes |

## Protocols the FAQ names

- Start with **UART, SPI, I2C**.
- Stretch: **low-speed USB**, **10 Mbit Ethernet**.
- Others: **JTAG, SWD, PS/2, CAN bus**.
- "Show us anything else your architecture makes possible that we haven't thought of."

## Design facts from the FAQ that constrain the chip

- 24 digital pins (8 in, 8 out, 8 bidir) + clock + reset. No analog pads. 1.2 V supply.
- I/O: ~10 ns round trip through pads, max output frequency ~66 MHz (estimates, not measured).
- Clock: **no target**; pick one that closes timing. RP2350 on the demo board gives 60 MHz (confirmed OK). Board clock measured at 60 MHz; jitter few ns.
- SRAM macros are **allowed** (IHP SRAM macro; Ken Pettit walkthrough; TT CMOS5L SRAM example has the `ExtendPowerStripes` step; LVS must match; IR-drop must show all VPWR/VGND connected). This is the lever for more instruction memory than flip-flops.
- Own SDC allowed via `PNR_SDC_FILE` / `SIGNOFF_SDC_FILE`.
- External parts on a Pmod allowed (3.3 V I/O on the demo board).
- Not required to be a CPU — must be **reprogrammable after fabrication**; must ship assembler/toolchain + example programs.
- Verification is a scoring theme: formal methods, constrained-random tests, AI-assisted verification.
- Prize: ~4 designs taped out on the March 2027 CMOS5L shuttle; winners announced early February.

## The endgame (what "done" means)

1. **Timing green on both gates** in CI:
   - `timing__setup_vio__count__corner:nom_slow_1p08V_125C == 0`
   - `timing__hold_vio__count == 0`
2. **Precheck runs and passes** (the actual submission gate; never run because `needs: gds`).
3. **Submission package complete**: repo public, README, ARCHITECTURE, VERIFICATION, assembler + example programs for UART/SPI/I2C at minimum; gate-level sim passing; `v1.0-tapeout` artefact set or its successor.
4. **As much feature as possible on the 8x4 tile**: the instruction memory is 64 words; `i2c_tx.asm` (101) and `spi_tx.asm` (80) do not fit — enlarge memory (SRAM macro) or split across the four engines.
5. **FPGA proof**: same RTL on the ALINX AX7010, bitstream loaded, two programs give different duty cycles (validate.sh).

## Current state (2026-12-31 11:4x UTC)

- **Closure gate: `closed`.** 11 of 11 gates pass on the release tree, no failures, nothing uncovered, `stale: false`. Verdict from `scripts/tt-jane-street-closure.mjs`.
- **Shipped artefact:** GDS `525efc68f0c0a3b6b740d95ec53ddc246f47d3e72e6587d23c6d34084b4c2bd3` — verified twice, once against the release tree and once against the GDS **inside** the CI's published `tt_submission` artefact (id `18318371470`).
- **Timing:** 0 setup, 0 hold, **+8.6827 ns** setup slack, **61.2847 MHz** fmax, route DRC 0, antenna 0, lint 0 errors / 16 warnings.
- **Precheck:** `PRECHECK_RC=0` on the shipped digest, by the official TinyTapeout action (CI run `52936778361`, job `163897832319`).
- **Gate-level sim:** 5/5 cocotb PASS. **Assembler:** 21/21.
- **FPGA:** route11 **converged** — `jane.fasm` + `jane.bit`, 51.35 MHz vs a 50 MHz constraint. The bitstream **loads onto the board**. The two-program property test **still fails** (both duty cycles 0.000): every chip register reads zero, diagnosed to `rst_n` on PL_KEY1 having no pull-up. A `PULLUP true` has been added and the design rebuilt.
- **Deadline:** 2027-01-19 11:59 UTC — 18 days, 23 hours.

Nineteen of the twenty gates are measurements with artefacts behind them.
The twentieth — the on-board property test — is named, open, and now
diagnosed to a single line of a constraint file. See
`docs/submission-readiness-2027-01-18.md` §2 and §6, and
`docs/fpga-validation/README.md`.
