# The RTL fix, and what it means for the submission

Written 2026-12-28 ~22:00 UTC, after the protocol-on-RTL run found a
host-bus bug.

## What changed in the RTL

`src/pio.sv` changed at **21:43 UTC**: two fixes, both in the host bus.

1. **`HR_ENGINE` had no offset of its own.** The offset map fell
   through to `default: wr_offset = 8'h00` — the PC. So a write to the
   `ENGINE` register also wrote the PC of whichever engine the window
   was showing. `HR_INSTR_A` had the same hole.

2. **The engine index was latched too early.** `commit_engine <=
   host_engine` is assigned on the same edge the `ENGINE` write is
   decoded, so a write to `ENGINE` itself committed against the
   *previous* engine. The window moved to the new engine one write
   late — so "load engine 1's program" put it into engine 0.

Together those meant the chip's four engines could not be addressed
individually from the host. The chip's own testbench only ever uses
engine 0, so it never met either.

## What this means for the shipped artefacts

**The submission artefacts predate the fix.**

| artefact | timestamp |
|---|---|
| `src/pio.sv` (fixed) | 21:43 |
| `submission/tt_um_jane_street.gds.gz` | 15:06 |
| `runs/t25ns_25ns/metrics.json` | 14:52 |
| the t25ns flow run's `final/` | 14:48 |

So the GDS in `submission/` was built from the RTL **before** the host
bus was fixed. The gate-level netlist, the LEF, the metrics and the
precheck all describe that earlier netlist.

### This is not a reason to panic, and it is not nothing

The fix is two lines of decode logic in a module the synthesis already
handles. It touches no timing path that the 25 ns closure depends on
in any structural way — but that is an argument, not a measurement, and
a tapeout does not take arguments.

**The honest state is: the submission is not tapeout-ready until the
flow is re-run on the fixed RTL and the gate is re-measured.**

### What re-running the flow means

The t25ns run took from 09:55 to 14:48 — about five hours. The
congestion numbers at the time of writing (21:57) are the FPGA run's,
not the ASIC flow's, and the ASIC flow is not running.

The steps are the ones `tools/install-25ns-submission.sh` already
describes:

1. run the LibreLane flow on the fixed `src/pio.sv` at 25 ns
2. read the measured gate out of the new `metrics.json`
   (setup violations 0, hold violations 0, route DRC 0)
3. replace the artefacts in `submission/` and rewrite the digest
   manifest from the bytes on disk
4. run the Tiny Tapeout precheck on the new GDS

**Until step 4 passes, the submission must not claim to be ready.**

## What IS ready

- The ten protocol programs, and the seven checked on the RTL.
- The RTL-level fix itself, with the test that found it.
- The verification story: assembler vs RTL, and model vs RTL.
- The repository's docs for the design and its verification.

## What is not

- The gate-level artefacts in `submission/` predate the fix.
- No new precheck has been run on a post-fix GDS.
- LIN, JTAG and one-wire are not yet checked on the RTL (they need the
  host's stimulus, which is not built).
