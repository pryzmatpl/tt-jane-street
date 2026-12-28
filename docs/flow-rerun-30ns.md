# Flow re-run at 30 ns — the contingency measurement

**Unit:** `synthesize: implement Re-run full host GDS flow and measure timing`
(plan `60df8ab5-bf30-4688-89eb-cdb01bfac4e0`, YouTrack `JAISIU-5339`)

**Status: the 30 ns run is a CONTINGENCY.** It is only *required* if the
measured 25 ns setup violation count is above 0. This file records the
outcome of that contingency, measured or `not_run` — never a projection.

---

## 1. Why 30 ns, and why only if needed

The Jane Street FAQ sets no target clock frequency ("There are no fixed
speed requirements"; "Pick one that closes timing after place-and-route"),
and this design counts protocol bit periods in **clock cycles**, so the
clock period is a free variable rather than a competition requirement.

The measured slack model in `docs/TIMING-12-VIOLATIONS.md` is
`slack(P) = -5.4311 + (P - 17)` ns, which predicts:

| clock period | predicted worst setup slack (slow corner) |
|---|---|
| 22 ns | -0.431 ns |
| 22.5 ns | +0.069 ns |
| 23 ns | +0.569 ns |
| 25 ns | +2.569 ns |
| 30 ns | +7.569 ns |

30 ns is the next step up if the 25 ns measurement does not close the
gate. It is run on its own isolated copy, so the 25 ns measurement is
never destroyed (`tt_tool.py --harden` does `shutil.rmtree("runs/wokwi")`)
and the two numbers are independent measurements, not two views of one
run.

## 2. The run is a clean A/B

The 30 ns copy is byte-identical to the 25 ns copy apart from **exactly
one** key in `src/config.json`:

```
CLOCK_PERIOD: 25 -> 30
```

verified by a key-by-key diff of the two `src/config.json` files, ignoring
the `//`-prefixed comment keys. The RTL (`src/project.sv`, `src/pio.sv`) is
byte-identical. The copy's git HEAD is `d900a24`, with the remote and
commit hash preserved so the flow writes a correct `commit_id.json`.

| | |
|---|---|
| Clock period | **30 ns** |
| Flow entry point | `tools/run_ci_like_runner.sh` (same CI-equivalent path as the 25 ns run) |
| LibreLane | 3.1.0rc1 |
| PDK root | `/home/piotro/.jaisiu/workspace/tt-pdk-ci` |
| Flow container | `ghcr.io/librelane/librelane:3.1.0rc1` |
| Isolated copy | host path `~/.jaisiu/flow-reruns/t30ns` |
| Start | see the run timestamp in the table below |

## 3. Measured values — 30 ns run

**Gate status: `not_run`.** This section is filled from the run's own
`final/metrics.json`, verbatim, when the run finishes.

<!-- MEASUREMENT-TABLE-30NS:BEGIN -->
| metric | key in `runs/wokwi/final/metrics.json` | measured value |
|---|---|---|
| setup violations (slow corner) | `timing__setup_vio__count__corner:nom_slow_1p08V_125C` | **not_run** |
| hold violations | `timing__hold_vio__count*` | **not_run** |
| route DRC errors | `route__drc_errors` | **not_run** |
| antenna violating nets | `antenna__violating__nets` | **not_run** |
| disconnected pins | `design__disconnected_pin__count` | **not_run** |
| utilisation | `design__instance__utilization` | **not_run** |
| die bbox | `design__die__bbox` | **not_run** |
| instance area / die area | `design__instance__area` / `design__die__area` | **not_run** |
| clock period | `resolved.json:CLOCK_PERIOD` | **30** (verified, flow-resolved) |
| run start (UTC) | — | **not_run** |
| run finish (UTC) | — | **not_run** |
<!-- MEASUREMENT-TABLE-30NS:END -->

**The setup gate is closed only if the measured
`timing__setup_vio__count__corner:nom_slow_1p08V_125C` is exactly `0`.**
Until that file exists, the gate is `not_run` — not closed, not failed.

## 4. How to read the run

```bash
# block until the metrics land, then print every gated value
bash tools/await_t30ns_metrics.sh
```

On the host the run lives at `~/.jaisiu/flow-reruns/t30ns/runs/wokwi` and
the runner log at `~/.jaisiu/flow-reruns/t30ns-run.log`.
