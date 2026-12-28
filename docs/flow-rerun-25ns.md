# Flow re-run at 25 ns — the measured setup gate

**Unit:** `extract: Re-run full host GDS flow and measure timing`
(plan `60df8ab5-bf30-4688-89eb-cdb01bfac4e0`, YouTrack `JAISIU-5339`)

**Status: IN PROGRESS — measured values are `not_run` until this file says
otherwise.** No number in this document is estimated, projected or modelled.
Every gate value below is either a verbatim measurement or an explicit
`not_run` with the blocker named.

---

## 1. What was run, and why it is a clean A/B

The full Tiny Tapeout GDS flow was launched on the host
(`piotro@172.17.0.1`) through the CI-equivalent path, in the runner image
`tt-ci-repro:full` with the nested `ghcr.io/librelane/librelane:3.1.0rc1`
flow container — the same two images the CI `gds` job uses.

| | |
|---|---|
| Clock period | **25 ns** (40 MHz) |
| Flow entry point | `tools/run_ci_like_runner.sh` (creates the user config, merges it, then runs `python -m librelane --docker-no-tty --dockerized --pdk ihp-sg13cmos5l --run-tag wokwi --force-run-dir runs/wokwi src/config_merged.json`) |
| LibreLane | 3.1.0rc1 |
| yosys | `yowasp-yosys` only, no native yosys — matches the CI runner |
| PDK root | `/home/piotro/.jaisiu/workspace/tt-pdk-ci` |
| Flow container | `ghcr.io/librelane/librelane:3.1.0rc1` |
| Start | 2026-12-28 09:55 UTC |
| Isolated copy | host path `~/.jaisiu/flow-reruns/t25ns` |

### The comparison is exact

The run was made from an isolated copy of the tree rather than the shared
one, for two reasons that are load-bearing:

1. `tt_tool.py --harden` calls `shutil.rmtree("runs/wokwi")`
   (`tt-support-tools/project.py:532`). A run in the shared tree would
   have **destroyed the 17 ns baseline** `runs/wokwi/final/metrics.json`
   that the plan's ground truth is quoted from. The baseline was backed
   up first, to `runs/_baseline_17ns_full/` (the full 668 MB `final/`
   tree, GDS and LEF included) and `runs/_baseline_backup_17ns/`
   (`metrics.json`, `resolved.json`, `sdc/`).
2. `src/config.json` in the shared tree is owned by a different unit
   (`760f964b`, "extract: Relax CLOCK_PERIOD in src/config.json"). It
   was **not** edited. The 25 ns value lives only in the isolated copy.

The isolated copy is `pryzmatpl/tt-jane-street` at commit `d900a24`
(git HEAD, remote and commit hash preserved so the flow writes a correct
`commit_id.json`). Diffing the two `src/config.json` files, **key by key,
ignoring the `//`-prefixed comment keys**, gives exactly one difference:

```
CLOCK_PERIOD: 17  ->  25
total differing keys: 1
```

The last commit to touch `src/` was `49f8349` at **2026-12-27 20:41:15
UTC**, one minute *before* the 17 ns baseline run started at 20:42. So
the 17 ns baseline and this 25 ns run differ by **exactly one variable:
the clock period**. `src/project.sv` and `src/pio.sv` are byte-identical
(`md5 753f86eb8f69c4e3e40afd73b3a2ecd2` and `935a0557308c8413626ae4797fb8a66b`).

### Confirmed independently by the flow's own resolved config

The flow writes `runs/wokwi/resolved.json` — its own fully-resolved
configuration, after merging the project config with the PDK's settings.
Diffing the baseline's `resolved.json` against the 25 ns run's gives
**exactly four differing top-level keys**:

| key | 17 ns baseline | 25 ns run |
|---|---|---|
| `CLOCK_PERIOD` | `17` | `25` |
| `DESIGN_DIR` | `.../workspace/tt-jane-street/src` | `.../flow-reruns/t25ns/src` |
| `FP_DEF_TEMPLATE` | `.../tt-jane-street/tt/tech/.../tt_block_8x4_pgvdd.def` | `.../t25ns/tt/tech/.../tt_block_8x4_pgvdd.def` |
| `VERILOG_FILES` | the two `.sv` under `tt-jane-street/src` | the same two `.sv` under `t25ns/src` |

One is the variable under test; the other three are the same files
reached through the isolated copy's path. **Every constraint and every
synthesis, placement and routing setting is identical** — the same
`MAX_FANOUT_CONSTRAINT = 10`, `PL_TARGET_DENSITY_PCT = 60`,
`RT_MAX_LAYER = Metal4`, `DIE_AREA = 0 0 1724.16 710.64`,
`SYNTH_STRATEGY = AREA 0`, `SYNTH_HIERARCHY_MODE = flatten`,
`RUN_POST_GRT_DESIGN_REPAIR = True`,
`GRT_DESIGN_REPAIR_MAX_WIRE_LENGTH = 10000`.

### Why 25 ns

The Jane Street FAQ states there is no target clock frequency ("There
are no fixed speed requirements"; "Pick one that closes timing after
place-and-route"), and this design counts protocol bit periods in **clock
cycles**, so the clock period is a free variable — not a competition
requirement. The measured worst-path slack model in
`docs/TIMING-12-VIOLATIONS.md` is `slack(P) = -5.4311 + (P - 17)`,
which predicts `+2.569 ns` at 25 ns. 25 ns was chosen over the
marginal 22.5 ns (`+0.069 ns`) and 23 ns (`+0.569 ns`) options to leave
real margin over the slow corner.

### Expected duration

The 17 ns baseline spans **5.11 h** across 78 steps (2026-12-27 20:42 →
2026-12-28 01:49 UTC). The dominant steps, measured from the baseline's
own step timestamps (each step directory's mtime is that step's **end**,
so a step's duration is the gap to the next one):

| step | baseline duration |
|---|---|
| `46-openroad-detailedrouting` | 137.9 min |
| `66-magic-drc` | 86.5 min |
| `44-openroad-resizertimingpostgrt` | 21.1 min |
| `41-openroad-repairdesignpostgrt` | 21.0 min |
| `67-klayout-drc` | 13.3 min |

Cumulative: step 38 (post-CTS STA) at 9.3 min, global routing at 18.8 min,
detailed routing complete at 200.0 min, LVS at 306.8 min, run end at
307 min. So the 25 ns run is expected to finish around **15:02 UTC**, with
`final/metrics.json` landing in that window.

---

## 2. Measured values — 25 ns run

**Gate status: CLOSED -- the measured setup violation count is exactly `0`.** Every value below is read verbatim from the run's own
`runs/wokwi/final/metrics.json`.

<!-- MEASUREMENT-TABLE-25NS:BEGIN -->

*Clock period: 25 ns. Verbatim from the flow's own output.*

| metric | key in `runs/wokwi/final/metrics.json` | measured value |
|---|---|---|
| setup violations (slow corner) | `timing__setup_vio__count__corner:nom_slow_1p08V_125C` | **0** |
| hold violations — `timing__hold_vio__count` | `timing__hold_vio__count` | **0** |
| hold violations — `timing__hold_vio__count__corner:nom_fast_1p32V_m40C` | `timing__hold_vio__count__corner:nom_fast_1p32V_m40C` | **0** |
| hold violations — `timing__hold_vio__count__corner:nom_slow_1p08V_125C` | `timing__hold_vio__count__corner:nom_slow_1p08V_125C` | **0** |
| hold violations — `timing__hold_vio__count__corner:nom_typ_1p20V_25C` | `timing__hold_vio__count__corner:nom_typ_1p20V_25C` | **0** |
| route DRC errors — `route__drc_errors` | `route__drc_errors` | **0** |
| antenna — `antenna__violating__nets` | `antenna__violating__nets` | **0** |
| antenna — `antenna__violating__pins` | `antenna__violating__pins` | **0** |
| antenna — `antenna_diodes_count` | `antenna_diodes_count` | **49** |
| antenna — `design__instance__area__class:antenna_cell` | `design__instance__area__class:antenna_cell` | **778.378** |
| antenna — `design__instance__count__class:antenna_cell` | `design__instance__count__class:antenna_cell` | **143** |
| antenna — `route__antenna_violation__count` | `route__antenna_violation__count` | **0** |
| disconnected pins — `design__critical_disconnected_pin__count` | `design__critical_disconnected_pin__count` | **0** |
| disconnected pins — `design__disconnected_pin__count` | `design__disconnected_pin__count` | **1** |
| utilisation (stdcell) | `design__instance__utilization` | **0.804884** |
| instance area | `design__instance__area` | **1208170** |
| die area | `design__die__area` | **1225260** |
| die bbox | `design__die__bbox` | **0.0 0.0 1724.16 710.64** |
| instance count | `design__instance__count` | **87365** |
| worst setup slack (slow) | `timing__setup__ws__corner:nom_slow_1p08V_125C` | **0.6721752233963078** |
| setup TNS (slow) | `timing__setup__tns__corner:nom_slow_1p08V_125C` | **0** |
| fmax (slow) | `timing__clock__fmax__corner:nom_slow_1p08V_125C__clock:clk` | **41.10519824151312** |
| max slew violations (slow) | `design__max_slew_violation__count__corner:nom_slow_1p08V_125C` | **457** |
| max cap violations (slow) | `design__max_cap_violation__count__corner:nom_slow_1p08V_125C` | **93** |
| max fanout violations (slow) | `design__max_fanout_violation__count__corner:nom_slow_1p08V_125C` | **29** |
| power grid violations | `design__power_grid_violation__count` | **0** |
| worst IR drop | `ir__drop__worst` | **0.000339** |
| clock period (resolved.json) | `CLOCK_PERIOD` | **25** |
| metrics file written (run completion) | `mtime` | **2026-12-28 14:49:39 UTC** |
| SDC create_clock | `sdc` | **create_clock -name clk -period 25.0000 [get_ports {clk}]** |

**Setup gate verdict: GATE CLOSED — the measured setup violation count is exactly `0`.**

<!-- MEASUREMENT-TABLE-25NS:END -->

**The setup gate IS closed: the measured count is exactly `0`.**
`timing__setup_vio__count__corner:nom_slow_1p08V_125C` = `0`.
The gate is closed.

## 3. 30 ns contingency

**Status: `not_run`.**

**Blocker:** the 25 ns run must complete and be read first — the
contingency is only *required* if the measured setup violation count at
25 ns is above 0. Launching it before that measurement exists would
spend ~5 h of the host and could produce a measurement of the wrong
thing.

**Also a practical blocker:** each run takes ~5 h 06 m of wall clock on
this host (the 17 ns baseline ran 2026-12-27 20:42 → 2026-12-28 01:49
UTC). Two runs back to back is ~10 h 15 m, which must fit before the
2027-01-18 deadline and alongside the other units in the plan.

---

## 4. Baseline for comparison (17 ns, verbatim)

From `runs/_baseline_backup_17ns/metrics.json` — the run that finished
2026-12-28 01:49 UTC. These are the plan's ground truth, reproduced here
so the 25 ns numbers have something to be read against.

| metric | baseline (17 ns) |
|---|---|
| `timing__setup_vio__count__corner:nom_slow_1p08V_125C` | **151** |
| `timing__hold_vio__count__corner:nom_slow_1p08V_125C` | 0 |
| `timing__setup__ws__corner:nom_slow_1p08V_125C` | -5.431074410590906 |
| `timing__setup__tns__corner:nom_slow_1p08V_125C` | -191.0757615103208 |
| `timing__clock__fmax__corner:nom_slow_1p08V_125C__clock:clk` | 44.58101315290952 |
| `route__drc_errors` | 0 |
| `antenna__violating__nets` | 1 |
| `design__disconnected_pin__count` | 1 |
| `design__instance__count` | 87385 |
| `design__instance__area` | 1208170 |
| `design__die__area` | 1225260 |
| `design__die__bbox` | `0.0 0.0 1724.16 710.64` |
| `design__instance__utilization` | 0.804938 |
| `design__max_slew_violation__count__corner:nom_slow_1p08V_125C` | 380 |
| `design__max_cap_violation__count__corner:nom_slow_1p08V_125C` | 96 |
| `design__max_fanout_violation__count__corner:nom_slow_1p08V_125C` | 27 |
| `design__power_grid_violation__count` | 0 |
| `ir__drop__worst` | 0.000509 |

Note the utilisation metric the flow itself reports
(`design__instance__utilization` = 0.804938) is the **stdcell**
utilisation, which excludes fill cells. Against the die area the plan's
ground truth quotes (1208170 / 1225260 = 0.986), the fill cells are
what take the die to its edge — the 8x4 boundary is exactly
`1724.16 x 710.64 um` = `tt_block_8x4_pgvdd.def`'s `DIEAREA`.

---

## 5. The two hazards that would have destroyed the evidence

Recorded because both are silent, and both cost a run.

**`harden()` deletes the baseline.** `tt-support-tools/project.py:532`
does `shutil.rmtree("runs/wokwi")` before the flow starts. Any run in
the shared tree erases the 17 ns metrics that the plan quotes as ground
truth. Backed up before launching; the run was done in a copy.

**The nested container needs the repo at one path on both sides.**
The first launch failed in **4 seconds**:

```
Error: Invalid value for '--force-run-dir': Directory 'runs/wokwi' does not exist.
=== FLOW EXIT: 1 ===
=== WALL SECONDS: 4 ===
```

Cause: `tools/run_ci_like_runner.sh` chooses its repo from `HOST_REPO`
(defaulting to the shared tree's path) and falls back to `REPO=/work`.
Setting `HOST_REPO` in the *host* shell does not help — `docker run`
does not pass it into the container — so the runner used `/work`, and
the host's `/work` is an empty root-owned directory, so LibreLane's
nested mount gave the flow container the wrong tree. This is exactly the
trap `docs/LOCAL-RUN.md:80-91` documents. Fix: pass it in with
`-e HOST_REPO=...` so the runner resolves the isolated copy. The
container path and the host path must then be identical.

---

## 6. How to read the run

```bash
# one-line state probe
bash tools/watch_t25ns.sh

# block until the metrics land, then print every gated value
bash tools/await_t25ns_metrics.sh
```

On the host, the run lives at `~/.jaisiu/flow-reruns/t25ns/runs/wokwi`
and the runner log at `~/.jaisiu/flow-reruns/t25ns-run.log`.

**The shared tree's `runs/wokwi` still holds the 17 ns baseline** and was
not touched by this run.
