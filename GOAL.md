# tt-jane-street — Goal

## Primary objective

Make the Jane Street protocol-emulator chip **finally submission ready**:
the shipped artefacts, the history that produced them, and the story that
explains them all agree with each other and with the RTL.

**Tapeout ready** is not a metaphor. It means: the GDS in `submission/`
was built from the `src/*.sv` in this repository, the gate was measured
on *that* GDS, and the Tiny Tapeout precheck passed on *those* bytes.

## Why this goal exists (the state at 2026-12-28 22:05 UTC)

A real RTL bug was found at 21:43 UTC by running the protocol programs
on the silicon instead of the model:

- `HR_ENGINE` had no offset of its own in the write-decode map, so it
  fell through to `8'h00` — the **PC** — and a write to `ENGINE` also
  wrote the program counter of whichever engine the window was showing.
- the engine index was latched before the `ENGINE` write was decoded, so
  a write to `ENGINE` committed against the **previous** engine.

Together: "load engine 1's program" put it into engine 0 and moved
engine 0's PC. Four engines, and no host could use more than one.
Every test was green because no test ever addressed a second engine.

**The shipped artefacts predate the fix:**

| | |
|---|---|
| `src/pio.sv` (fixed) | 21:43 |
| `submission/tt_um_jane_street.gds.gz` | 15:06 |
| `submission/metrics.json` | 15:06 |
| the t25ns flow run's `final/` | 14:48 |

So the GDS, netlist, LEF, metrics and precheck describe the netlist
**before** the fix. The reconciler says "setup 0, hold 0, gates GREEN"
and means it — about a different design than the one in the repository.

The rebuild is running (launched 22:00 UTC, ~5 h).

## Definition of done

A box is ticked only with a number and a timestamp behind it.

- [ ] **Rebuild finishes** — `flow-reruns/t25ns/runs/wokwi/final/metrics.json`
      exists, from the fixed `src/pio.sv`.
- [ ] **Gate re-measured on the rebuild** — setup violations 0, hold
      violations 0, route DRC 0, all read out of the **new** metrics.
- [ ] **`submission/` carries the rebuilt bytes** — GDS, LEF, netlist,
      metrics, and both digest manifests rewritten from those bytes.
- [ ] **Precheck passes on the rebuilt GDS** — `PRECHECK_RC=0` on those
      exact bytes, not on the 15:06 ones.
- [ ] **`submission_stale` is false** in `tools/reconcile-state.jsonl`
      (it compares the RTL mtime against the shipped metrics mtime).
- [ ] **FPGA bitstream built and validated** — `fpga/build/jane.bit`
      from the same RTL, and the property test run on the board.
- [ ] **Assets coherent** — README's tapeout table, `docs/THE-GDS.md`,
      `docs/FLOW-STATE.md`, `docs/submission-readiness-2027-01-18.md`
      all quote the rebuilt numbers and the same commit.
- [ ] **History coherent** — the blog post (`docs/BLOG.md`) tells the
      story including the bug, the fix and the rebuild; the YouTrack
      epic JAISIU-5339 records the final state.

## Non-negotiables

- A `not_run` is a valid result. Report it as `not_run`. Never upgrade it.
- Never claim a gate is closed without the number that closes it.
- The numbers are not the gate. The numbers **and** the provenance are
  the gate. `submission_stale` exists for exactly this.
- Do not ship a design whose artefacts disagree with its source.

## How the cron uses this

`jane-street-reconciler` (cron id `8bf9df07-0db4-4f43-9a85-923badef83f5`,
every 15 min) runs `tools/reconcile.sh` and reads the JSON line it
prints. The probe now reports `submission_stale`, `rtl_fix_present`,
`rebuild_step`, `rebuild_final` and the rebuild's own metrics, so **a
tick can never again report GREEN on a pre-fix artefact**.

The reconciler's job is to walk this checklist, one tick at a time, and
to report the single next thing that is true.
