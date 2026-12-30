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
