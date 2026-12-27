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

## Current state (2026-12-27 22:0x UTC)

- Flow `runs/wokwi` (host prizm): **step 46 detailed routing**, 10000 µm wire-cap probe, alive.
- Last completed run: setup 12 viol (WNS −1.3196 ns), hold 8,674 viol (WNS −0.1766 ns at fast corner).
- Error-path cause: wire-length repair buffers (11,039 inserted; 26 on the violating path, 8.94 ns of a 19.78 ns arrival); hold cause was the single-corner resizer override (removed in `5fc1957`).
- FPGA: nextpnr routing (iteration 7000, ~54k arcs left), route1 retry alive.
- Reconciler: `tools/reconcile.sh` + cron `jane-street-reconciler` (`8bf9df07-…`) every 15 min.
