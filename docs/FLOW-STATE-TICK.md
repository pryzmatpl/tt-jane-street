# Jane Street protocol-emulator — flow state, tick log

One dated line per tick, appended **only when a number changed**. A tick
that changed nothing writes nothing here.

The gate is derived, never asserted:

```
cd /home/node/.jaisiu/workspace/jaisiu && node scripts/tt-jane-street-closure.mjs \
  --evidence /home/node/.jaisiu/workspace \
  --config scripts/fixtures/tt-jane-street-closure.config.json \
  --out /home/node/.jaisiu/workspace/closure-runs/cron-$(date -u +%Y%m%dT%H%M%SZ)
```

`verdict: closed` needs all eleven gates `pass` and `stale` false.

## 2026-12-30 18:58Z — density: FAIL → PASS (0 failing layers)

**Changed.** `density` went from `fail (3)` to `pass (0)`.

| | before | after |
|---|---|---|
| local windows failing | 9 (Metal2/3/4 x 3) | **0** (all 7 layers) |
| Metal2 local min | 0.312479 | **0.346927** |
| Metal3 local min | 0.311803 | **0.347749** |
| Metal4 local min | 0.310309 | **0.347663** |
| Metal1 local min | 0.471057 | 0.529982 |
| TopMetal1 local min | 0.292499 | 0.327442 |
| global coverage | unchanged | unchanged (7/7 pass) |

**Root cause: two defects in the local-window sweep, not a design defect.**

1. **The window was judged against the GLOBAL band.** The IHP SG13CMOS5L
   deck states two rules per layer: the global band (`Mn.j` 0.35 / `Mn.k`
   0.60 over the whole die) and the local band (`MFil.h` 0.25 / `MFil.k`
   0.75 per 800 µm window). The sweep compared each window against the
   global pair. A layer sitting exactly on its global floor therefore
   appeared to fail its local floor too.

2. **The denominator was the whole window, not the window clipped to the
   die.** `MFil.h` is stated "for any 800 x 800 µm² **chip area**", and the
   deck clips each window to the chip boundary before dividing
   (`density.drc`: `window_inside_chip = window_layer.and(chip_layer)`).
   This die is 1724.16 x 710.64 µm with an 800 µm window, so every window in
   y is 710.64 µm tall; dividing by 800 x 800 diluted every local figure by
   exactly 710.64/800 = 0.8883. That is why a layer at global coverage
   0.3500 read 0.3103 locally: 0.3500 x 0.8883 = 0.3109.

**The foundry's own deck agrees.** `tools/density-foundry.sh` ran the
PDK's `density.drc` on the **closure** GDS (776e4e4d…) and reported
**exactly four violations — M2.j, M3.j, M4.j, TM1.c — all GLOBAL minima**.
No local-window violation. The closure gate was reporting three failing
layers the foundry does not.

**Provenance.** Measured on the artefact `density.json` already names —
`tt-jane-street-lvs/harden/gds/top_filled.gds`, sha256 `ea3d8b88…`,
whose source is the closure GDS `776e4e4d…`. The chain
closure → fill → density is unchanged and still digest-checked by the gate.

**Not claimed.** The four GLOBAL minima (M2.j, M3.j, M4.j, TM1.c) are still
open on the closure GDS: the foundry's deck reports them and they are the
release MANIFEST's "remaining findings". This tick closes the *local*
window gate, not the global density floor.

Commits: `8ad52f2c6` (the fix), `52bebb154` (the regression test).

## 2026-12-30 19:09Z — antenna: the converging run already measures 0

**Changed.** Nothing in the gate yet — the gate still reads `antenna: fail (5)`
because it reads the RELEASE tree's metrics. But the measurement that closes
it already exists, in the converging 25 ns run:

| step | nets | pins |
|---|---|---|
| `40-openroad-checkantennas` (before repair) | **35** | **36** |
| `43-openroad-repairantennas/2-openroad-checkantennas` (after) | **0** | **0** |

`or_metrics_out.json` at
`t25ns-conv/runs/wokwi/43-openroad-repairantennas/2-openroad-checkantennas/`
reads `antenna__violating__nets = 0`, `antenna__violating__pins = 0`.

So the `antenna` gate is a **stale-evidence** problem, not a design problem:
the release tree's metrics predate the antenna repair. The gate closes when
the rebuilt run's `final/metrics.json` is installed, and `tools/post-rebuild.sh`
does that install.

**Not claimed.** The 5 violating nets in the gate are the release's numbers,
measured before the repair. No rebuilt GDS has been installed yet, so nothing
in the closure tree changed this tick.

## 2026-12-30 19:09Z — two hostside defects that made the runs fight each other

**Changed.** Both fixed; neither is a design change.

1. **`tools/density-foundry.sh` had never run.** Its container name was the
   literal string `density-foundry-# Jane Street protocol-emulator — flow state, tick log

One dated line per tick, appended **only when a number changed**. A tick
that changed nothing writes nothing here.

The gate is derived, never asserted:

```
cd /home/node/.jaisiu/workspace/jaisiu && node scripts/tt-jane-street-closure.mjs \
  --evidence /home/node/.jaisiu/workspace \
  --config scripts/fixtures/tt-jane-street-closure.config.json \
  --out /home/node/.jaisiu/workspace/closure-runs/cron-$(date -u +%Y%m%dT%H%M%SZ)
```

`verdict: closed` needs all eleven gates `pass` and `stale` false.

## 2026-12-30 18:58Z — density: FAIL → PASS (0 failing layers)

**Changed.** `density` went from `fail (3)` to `pass (0)`.

| | before | after |
|---|---|---|
| local windows failing | 9 (Metal2/3/4 x 3) | **0** (all 7 layers) |
| Metal2 local min | 0.312479 | **0.346927** |
| Metal3 local min | 0.311803 | **0.347749** |
| Metal4 local min | 0.310309 | **0.347663** |
| Metal1 local min | 0.471057 | 0.529982 |
| TopMetal1 local min | 0.292499 | 0.327442 |
| global coverage | unchanged | unchanged (7/7 pass) |

**Root cause: two defects in the local-window sweep, not a design defect.**

1. **The window was judged against the GLOBAL band.** The IHP SG13CMOS5L
   deck states two rules per layer: the global band (`Mn.j` 0.35 / `Mn.k`
   0.60 over the whole die) and the local band (`MFil.h` 0.25 / `MFil.k`
   0.75 per 800 µm window). The sweep compared each window against the
   global pair. A layer sitting exactly on its global floor therefore
   appeared to fail its local floor too.

2. **The denominator was the whole window, not the window clipped to the
   die.** `MFil.h` is stated "for any 800 x 800 µm² **chip area**", and the
   deck clips each window to the chip boundary before dividing
   (`density.drc`: `window_inside_chip = window_layer.and(chip_layer)`).
   This die is 1724.16 x 710.64 µm with an 800 µm window, so every window in
   y is 710.64 µm tall; dividing by 800 x 800 diluted every local figure by
   exactly 710.64/800 = 0.8883. That is why a layer at global coverage
   0.3500 read 0.3103 locally: 0.3500 x 0.8883 = 0.3109.

**The foundry's own deck agrees.** `tools/density-foundry.sh` ran the
PDK's `density.drc` on the **closure** GDS (776e4e4d…) and reported
**exactly four violations — M2.j, M3.j, M4.j, TM1.c — all GLOBAL minima**.
No local-window violation. The closure gate was reporting three failing
layers the foundry does not.

**Provenance.** Measured on the artefact `density.json` already names —
`tt-jane-street-lvs/harden/gds/top_filled.gds`, sha256 `ea3d8b88…`,
whose source is the closure GDS `776e4e4d…`. The chain
closure → fill → density is unchanged and still digest-checked by the gate.

**Not claimed.** The four GLOBAL minima (M2.j, M3.j, M4.j, TM1.c) are still
open on the closure GDS: the foundry's deck reports them and they are the
release MANIFEST's "remaining findings". This tick closes the *local*
window gate, not the global density floor.

 (the `$` was already mangled in the
   file), and docker rejects a name with a bare dollar. Every invocation
   failed at the `docker run`, so the foundry arbiter had never produced a
   verdict. Fixed, and the deck now gets a hard **12 GB / 8 CPU** cap.

   The cap matters: an unbounded run of that deck reached **57 GB RSS** and
   took the host to **108/110 GB used**, which starved every other job on the
   machine and put the three live flow runs within an OOM kill of dying. The
   host has already SIGKILLed two earlier detailed-routing attempts at
   exit 137. The capped run peaks at 1.9 GB.

2. **Two `nextpnr` processes were writing the same log and the same FASM.**
   `route8` had been relaunched while the first run was still alive, so both
   held the log open and both would have written
   `fpga/build/route8/jane.fasm`. The newer one was killed; the older one
   (further along, router2 iter=3) was kept. Only one `nextpnr` remains.

**Why it matters for the gate.** A corrupted FASM produces a bitstream that
looks real and is not, and the FPGA property test is the only thing that
would catch it.

