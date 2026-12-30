# What the reconciler found on 2026-12-30

Everything below carries the number or the file that backs it. A claim
without an artefact is not a claim.

## 1. The reconciler cron was gone

The gateway's cron store (`/home/node/.jaisiu/cron/jobs.json`) held two
jobs: `behavior-staleness` and `palace-health-weekly`. The Jane Street
reconciler `8bf9df07-0db4-4f43-9a85-923badef83f5` was not among them.
Its last tick was `2026-12-30T10:34:05Z` — **7.2 h stale** — with 252
ticks recorded in `tools/reconcile-state.jsonl`.

Nothing was watching either front. That is why two DRT attempts died
silently and a nextpnr pair sat frozen for hours without anyone
noticing.

**Fixed:** recreated as `eb0afd4b-cd76-4874-9a59-84d53eeed1b2`
(`jane-street-reconciler-fixer`, every 15 min, `agentTurn`). It is an
`agentTurn` and not a `command` payload because this deployment has no
`CRON_COMMAND_ENABLED` set, so a command job would never run.

## 2. The probe was lying about liveness, in two ways

The probe's job is to report what is true. It was reporting what was
not.

**(a) `rebuild_alive` was a false negative.** It counted processes
matching `run_ci_like_runner` — the ORIGINAL launcher's wrapper name.
Every later resume container runs `python3 -m librelane` instead, so the
grep matched nothing. It reported `rebuild_alive: 0` for **88
consecutive ticks** while a DRT was burning 1500 % CPU. It now counts
`openroad` and `librelane` as well, and reports 3.

**(b) The rebuild was watched in the wrong tree.** The probe read
`.../flow-reruns/t25ns/runs/wokwi`, but the live DRT writes to
`.../flow-reruns/t25ns/src/runs/wokwi`. The live tree was invisible to
it. Both are read now, plus the DRT step log's size and mtime.

**(c) The FPGA log was read from the wrong place.** The probe read
`fpga/build/route*/nextpnr.log`, but the live routers write to
`~/jane-route*-logs/`. The probe was reading stale copies — which is
why it reported "iter=99, frozen since 2026-12-29" while two routers
were running. It now takes the newest log from both places and reports
`route_log_age_s`, so a stuck router reads as a stale log rather than a
healthy process.

Fixed in commit `5573008`.

## 3. Two nextpnr runs were burning cores and making no progress

`nextpnr-xilinx` pids `146446` (`--threads 4`) and `154391`
(`--threads 1`) were both stuck at `iter=27 overused=13033`, logs frozen
at 17:29 and 17:39, no `.fasm`, no `.bit`. The earlier route5 died at
`iter=99` on 2026-12-29 11:45 after 19 h.

Both were killed and a single clean route started (`fpga/build/route8`)
with the settings `fpga/build.sh` records as MEASURED: placer `sa`
(not heap), router `router2` (not router1), `--threads 16`, `--freq 50`.

One trap: the XDC is an **output** option (`-o xdc=...`), not
`--xdc`. The first attempt died with `unrecognised option '--xdc'`.

## 4. The DRT was being run with a config that does not converge

The live 25 ns run uses `MAX_FANOUT_CONSTRAINT = 10` and
`GRT_DESIGN_REPAIR_MAX_WIRE_LENGTH = 10000`. That second value is a
**probe** — commit `49f8349` is titled *"Probe: wire cap 10000 to
measure whether the 350 um cap is what pushes DRT past 6h"*.

`docs/BUILD-COMPLETES.md` records the config that DID converge:

> `MAX_FANOUT_CONSTRAINT = 0`, `MAX_TRANSITION_CONSTRAINT = 0`,
> `CTS_SINK_CLUSTERING_ENABLE = true`, `RUN_POST_GRT_DESIGN_REPAIR = true`,
> `GRT_DESIGN_REPAIR_MAX_WIRE_LENGTH = 200`

and reports the whole DRT finishing **in under an hour**, against the
73-minutes-for-one-iteration that stopped the previous run.

So a second run was launched with that config (plus the competition-legal
25 ns clock and the fixed `src/pio.sv`, sha `9d31fc08…`) at
`/home/piotro/.jaisiu/flow-reruns/t25ns-conv`, via
`tools/launch-conv-25ns.sh`.

Two launch traps, both recorded in the script's comments:

* the flow image must be **`tt-ci-repro:full`**, not
  `ghcr.io/librelane/librelane:3.1.0rc1` — the latter has no `chevron`
  module and no `docker` binary, so `tt_tool.py` dies with
  `ModuleNotFoundError: No module named 'chevron'`;
* the tree needs a `.git` directory — `project.py:311 get_git_remote`
  fails without one.

The converging run reached **step 46 (`46-openroad-detailedrouting`)** at
18:27 UTC, with the DRT running at ~980 % CPU.

## 5. The density "failure" is probably a band mis-measurement

The closure gate's density gate reads `density.json`, and that file
compares the **800 µm local windows** against the **global band**
(0.35 for the metals), because the profile interface carries one pair of
numbers per layer.

The deck has TWO rules per layer and they are different numbers. From
the PDK's own rule file
(`libs.tech/klayout/tech/drc/rule_decks/sg13cmos5l_tech_default.json`):

| rule | meaning | `ihp-sg13cmos5l` | `ihp-sg13g2` |
|---|---|---|---|
| `Mn.j` | **global** min metal density | 0.35 | 0.35 |
| `MFil.h` | **local** min, per 800×800 µm² | **0.25** | **0.25** |
| `AFil.g` / `AFil.g2` | Activ global / local | 0.35 / 0.25 | — |

Both foundries say **25 %** for the local band. The measured local
minima on the closure GDS are:

| layer | local min | vs `MFil.h` 0.25 | vs global 0.35 |
|---|---|---|---|
| Metal2 | 0.3125 | **PASS** | FAIL |
| Metal3 | 0.3118 | **PASS** | FAIL |
| Metal4 | 0.3103 | **PASS** | FAIL |

**Every layer passes the foundry's own local rule.** The gate's failure
is an artefact of measuring the local band against the global limit.

`tools/density-foundry.sh` settles it with the deck itself. Two facts
from its first run, on the closure GDS (`776e4e4d…`):

```
Metal1     Density % = 41.01%  [Min = 35.00%,  Max = 60.00%]
Metal2     Density % = 16.36%  [Min = 35.00%,  Max = 60.00%]
Metal3     Density % = 22.98%  [Min = 35.00%,  Max = 60.00%]
Metal4     Density % = 13.84%  [Min = 35.00%,  Max = 60.00%]
```

The closure GDS has **no fill cells**, and a density rule counts drawing
**plus** filler. So the fill-inclusive artefact
(`tt-jane-street-lvs/harden/gds/top_filled.gds`) is the correct input,
and that run is in flight.

Note also: the project's own foundry DRC log says **`Minimum DRC
enabled: false`** (`tt-jane-street-lvs/harden/tapeout/decks/drc/drc.log:16`),
so the density rules were never checked in that run at all.

Two tooling facts worth keeping:

* the deck requires KLayout **>= 0.29.11**; the `openlane2` image ships
  0.29.10 and refuses to start. `tt-precheck:local` has 0.30.14 and
  works.

## 6. The antenna residual is a known, documented item

`release/tt_um_jane_street/metrics.json`:

```
antenna__violating__nets  = 5
antenna__violating__pins  = 7
antenna_diodes_count      = 1121
```

`docs/FLOW-STATUS.md:695` records the path: the first check found **240
violating nets / 467 pins**; the flow inserts 1,121 diodes and reduces
that to 5 nets / 7 pins. Raising the GRT repair margin to 15 made it
**worse** (302 → 332) — each repair iteration inserts jumpers that are
themselves antennae, so the procedure oscillates.

This must be re-measured on the rebuilt metrics. The converging config
sets `MAX_FANOUT_CONSTRAINT = 0`, which removes the driver of the long
nets the antenna effect rides on — but that is a hypothesis, not a
measurement, and it stays `FAIL` until the number says otherwise.

## 7. The LVS device mismatch is probably the power nets

`tt_um_jane_street_extracted.cir` has 533,554 device lines, and the
first two device classes are:

```
138309  VDD|VPWR
105984  VGND|VSS
```

Those two alone are 244,293 of the 533,554 — and the layout/schematic
device counts are 672,575 vs 109,740. The gap is larger than the power
devices, so this is a hypothesis, not a verdict: the layout side is
counting devices (power stripes, and possibly fill cells) that the
schematic does not have. The LVS run was in **strict port mode** and
reported `Netlists don't match` after 12,931 s. It stays `inconclusive`
until it produces a verdict.
