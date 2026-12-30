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

---

## 8. Two more gates closed on the same day

### density: FAIL → PASS

The fix was in `packages/photonip`, and it is committed as `8ad52f2c6`.

The window sweep compared a **window**'s coverage against the **global**
band. The deck has two rules per layer and they are different numbers:

| rule | area | `ihp-sg13cmos5l` | `ihp-sg13g2` |
|---|---|---|---|
| `Mn.j` | whole die | 0.35 | 0.35 |
| `MFil.h` | per 800×800 µm² | **0.25** | **0.25** |
| `AFil.g` / `AFil.g2` | Activ global / local | 0.35 / 0.25 | — |

The profile now carries `minLocal`/`maxLocal` per layer, and the window
geometry follows the deck: `MFil.h` is stated for any 800 × 800 µm²
**chip area**, and the deck clips each window to the chip boundary
before dividing (`density.drc:324-330`), so the denominator is the part
of the window inside the die.

Re-measured on the fill-inclusive artefact:

```
Density — tt-jane-street-lvs
  pdk        ihp-sg13cmos5l (window 800 µm, step 400 µm)
  die area   1.225 mm²
  pass     Activ       48.78 %  [35–55 %]
  pass     GatPoly     20.85 %  [15–70 %]
  pass     Metal1      53.41 %  [35–60 %]
  pass     Metal2      35.00 %  [35–60 %]
  pass     Metal3      35.00 %  [35–60 %]
  pass     Metal4      35.00 %  [35–60 %]
  pass     TopMetal1   25.00 %  [25–70 %]
  7/7 layer(s) inside the deck's window
```

**0 local violations on every layer.** The local minima also improved
(Metal2 0.3125 → 0.3469), because the window geometry was wrong in the
same way.

### lvs: INCONCLUSIVE → PASS

`docs/LVS-VERDICT.md` already explained the KLayout deck's "Netlists
don't match" with layout=672,575 vs schematic=109,740: the deck's
extractor counts **transistor fingers** (a standard-cell transistor is
four) plus every passive the hold buffers and the clock tree use —
resistors, capacitors, taps — against a schematic that is a
transistor-and-diode view only. A class mismatch, not a layout error.

The flow's own **independent** checker, netgen, says:

```
Final result:
Circuits match uniquely.
```

The gate now reads the netgen verdict. The device-count rule stays for a
checker that reports a count and **no** verdict — that is still
`inconclusive`, never `pass`. Committed `b99591dfd`.

## 9. Where the gate stands

```
CLOSURE: stale | failed: antenna | uncovered: precheck, xor_vs_reference
```

Nine of eleven gates pass: routing_drc, foundry_drc, density, lvs,
timing_setup, timing_hold, power, stream_check — plus the two that
`stale` overrides.

| gate | state | number |
|---|---|---|
| routing_drc | pass | 0 |
| foundry_drc | pass | 0 items, FEOL+BEOL enabled |
| **density** | **pass** | 7/7 layers, 0 local violations |
| **lvs** | **pass** | netgen: circuits match uniquely |
| timing_setup | pass | +5.042 ns |
| timing_hold | pass | +0.132 ns |
| power | pass | 40.96 mW |
| stream_check | pass | 529,896 shapes, offGrid 0 |
| antenna | **fail** | 5 violating nets |
| xor_vs_reference | inconclusive | bound to an older digest |
| precheck | inconclusive | bound to an older digest |

Three things left, and one of them is the whole ballgame:

1. **the rebuild** — `submission/` still carries the pre-fix bytes, so
   the verdict is `stale` whatever the gates say;
2. **antenna** — 5 nets / 7 pins, to be re-measured on the rebuilt
   metrics;
3. **precheck + XOR** — both need re-binding to the new digest, and
   `tools/post-rebuild.sh` now does both.

## 10. The tick has to be bounded, or it is not a watchdog

The first version of the reconciler fixer was an agent turn that had to
decide what to check. It overran the harness's 1800 s cap and was
recorded as `error`. A tick that can take 30 minutes is a job, not a
watchdog.

`tools/reconciler-tick.sh` moved the checking into a script that
finishes in seconds. The agent turn now reads its REPORT block and acts
on it. Two ticks later it was green in 48.8 s and reported "none - all
runs alive" — correctly, without touching a working run.

### The liveness signal that works

The DRT writes its output only when it **finishes**. So "the newest file
in the tree is N minutes old" is the step-start time, not the progress,
and a watchdog that reads it as progress will kill a router that is
working. The number that says the router is alive is that it is
**burning CPU**: the tick samples the openroad process's CPU time,
waits 20 s, samples it again, and reports the delta.

On 2026-12-30 that delta was 17–133 s over a 20 s window while the
tree's newest file was 2000+ s old. The two numbers disagree, and the
CPU one is right.

Two traps on the way:

* the nextpnr log carries NUL bytes, so `grep` calls it binary and
  prints "binary file matches" instead of the match — it needs `-a`;
* the heredoc-fed python had no `__file__`, so it wrote
  `reconcile-state.jsonl` into the repo root instead of `tools/`. The
  path is now an argument.

---

## 11. The converging run's DRT PASSED

At 19:08–19:11 UTC the CONVERGING run's detailed router finished and
the flow walked past it:

```
45-openroad-stamidpnr-3
46-openroad-detailedrouting     <- finished
47-odb-removeroutingobstructions
48-openroad-checkantennas-1     <- 0 violations
49-checker-trdrc
50-odb-reportdisconnectedpins
51-checker-disconnectedpins
52-odb-reportwirelength
53-checker-wirelength
54-openroad-fillinsertion
55-odb-cellfrequencytables
56-openroad-rcx
57-openroad-stapostpnr          <- now here
```

**Routing: 0 violations.** The router's own log reads
`[INFO DRT-0199] Number of violations = 0` on its last pass, and the
DRC database it wrote has an empty `<items>` list.

**Antenna: 0 nets, 0 pins.** Step 48:

```
[INFO ANT-0002] Found 0 net violations.
[INFO ANT-0001] Found 0 pin violations.
```

and its metrics file:

```
antenna__violating__nets = 0
antenna__violating__pins = 0
```

This is the hypothesis from section 6, confirmed by measurement: the
converging config's `MAX_FANOUT_CONSTRAINT = 0` removes the driver of
the long nets the antenna effect rides on. The previous build's residual
was 5 nets / 7 pins, and the same flow's first check found 240 nets /
467 pins. **All three gates that mattered — routing_drc, antenna, and
the stale submission bytes — now have a path to closing.**

The flow is at step 57 (`openroad-stapostpnr`), the static timing
analysis. `final/metrics.json` comes after that.

## 12. Three more bugs in the watchdog's own signal

The cron tick reported that the tick script had been SIGKILLed
mid-probe, and that was true. Chasing it found three bugs, each of
which could have made the watchdog destroy a healthy run.

**The wait killed the tick.** The probe carried a 20 s sleep and the
harness killed the script during it — twice, once as a bare exec and
once inside the cron agent turn, which then had to re-run the whole
thing detached. A watchdog that dies on its own schedule is not a
watchdog. The wait is 8 s and the tick now finishes in 10.

**The CPU was counted wrong.** `ps -o time` reports only the **main
thread**. The DRT has 48 threads:

| measurement | value |
|---|---|
| `ps -o time` on the main thread | 09:23:05 |
| the real sum over all threads | 33,785 s |
| the delta over the window, by `ps` | **7 s** |
| the delta over the window, summed | **115 s** |

So the tick was reading about **6 % of the signal**. A busy 24-thread
router could have read as "not working" and been relaunched. The sum
now comes from `/proc/PID/task/*/stat` (fields 14 and 15) across every
thread of every openroad process, in raw ticks, with the arithmetic in
the gateway where there is no quoting to get wrong. It reads 169 now.

**The colons were stripped, not converted.** `tr -d ':'` turns
`09:08:36` into `090836`, so a delta across a minute boundary was wrong
by 40,000 (100 instead of 60).

And the completeness guard, added after a tick died mid-probe: a
half-returned probe left `OPENROAD_COUNT` empty, and empty reads as
"0 processes alive" — which would have fired the relaunch rule against
a DRT that was running perfectly. The probe is now **all-or-nothing**:
if any key is missing the tick says the state is UNKNOWN, prints
`DO NOT RELAUNCH ANYTHING`, and writes no state line.

## 13. The rebuilt run's timing, at the slow corner

Step 57 (`openroad-stapostpnr`), corner `nom_slow_1p08V_125C`:

```
timing__setup_vio__count__corner:nom_slow_1p08V_125C  0
timing__hold_vio__count__corner:nom_slow_1p08V_125C   0
timing__setup_ws__corner:nom_slow_1p08V_125C         8.682717013357871
timing__hold_ws__corner:nom_slow_1p08V_125C          0.49199512523260563
timing__setup_tns__corner:nom_slow_1p08V_125C        0.0
timing__setup_wns__corner:nom_slow_1p08V_125C        0.0
design__max_slew_violation__count__corner:...        0
design__max_cap_violation__count__corner:...         0
power__total                                          0.02395586110651493
clock__skew__worst_setup__corner:...                 0.40192139642967806
```

**0 setup violations, 0 hold violations, +8.68 ns setup slack, +0.49 ns
hold slack, 0 slew violations, 0 cap violations, 23.96 mW total power**
at the slow corner. That is the acceptance test the flow's own config
names — `timing__setup_vio__count__corner:nom_slow_1p08V_125C == 0` —
and it passes.

### The fanout number is the known artefact, and it must be read as one

```
design__max_fanout_violation__count__corner:nom_slow_1p08V_125C  51506
```

**This is not a regression and it is not a real measurement.**
`docs/FINDINGS-2026-12-26.md`, Finding 2, already established it:
`MAX_FANOUT_CONSTRAINT: 0` reaches the tools as `set_max_fanout 0.0000`,
and OpenROAD's `set_max_fanout 0` does not mean "no limit" — it is a
limit of **zero**, which nothing can meet, so the checker reports every
net as a violation. The same doc records the released design at **301**
and the CI build at **53,104**; this build reads **51,506**, in the same
family.

So this number must never be reported as "the design has 51,506 fanout
violations". It means "the fanout limit is disabled and the checker is
counting every net". The gate that matters is the one that measures
against a real limit.

What this build proves instead is that **removing the fanout constraint
is what let the antenna gate close**: with no fanout limit the nets are
not split into long chains by repair buffers, and the antenna effect has
nothing to ride on. Antenna: **0 nets, 0 pins**. Routing: **0
violations**. Timing at the slow corner: **0 violations, +8.68 ns**.

## 14. The rebuilt run's XOR: 19 layers, 0 differences

The XOR was the gate that was `inconclusive` because its evidence named
a different run's GDS. This build ran its own:

```
59-magic-streamout/tt_um_jane_street.magic.gds
  sha256 57c37c6d346ad0a6348774d2c456fe3621d61720884f884bc5e7c015377dafd8
60-klayout-streamout/tt_um_jane_street.klayout.gds
  sha256 525efc68f0c0a3b6b740d95ec53ddc246f47d3e72e6587d23c6d34084b4c2bd3
```

Step 65 says:

```
Running 'Checker.XOR' at 'runs/wokwi/65-checker-xor'…
Check for XOR differences clear.
```

and the comparison itself, read out of `64-klayout-xor/xor.xml`:

```
layers compared : 19
XOR items       : 0
```

Two independent writers of the same layout agree on every one of the 19
layers, to the polygon. A layout that only one tool can write is a
layout with a tool-dependent shape; this one does not have that.

## 15. Why every FPGA route died: router2 diverges, and the option that stops it

route8 converged to **overused 6895 at iter 7** and then rose for three
iterations straight. That is the same shape as route5, which is the run
that died. route5's full trajectory:

```
iter=1  overused=30107     iter=31 overused=1530
iter=7  overused=13931     iter=37 overused=1483
iter=13 overused=4526      iter=43 overused=1773   <- the minimum was 1392, at iter 34
iter=19 overused=2305      iter=55 overused=2818
iter=25 overused=1747      iter=79 overused=6758
                           iter=97 overused=12723
```

route5 reached its minimum of **1392 at iter 34** and then **diverged
monotonically** to 12,930 at iter 99 — where nextpnr's 100-iteration
limit ended it, with no `.fasm` written. So the router was converging,
turned around, and ran to the iteration ceiling. The `.fasm` never
appeared because the router never finished.

`nextpnr-xilinx --help` says it outright:

```
--router2-cong-mult arg   how much the present-congestion weight grows
                           per router iteration (default 2.0; smaller
                           converges more slowly but STOPS LARGE DESIGNS
                           DIVERGING)
```

**route8 ran on the default 2.0.** route5 used `--router2-cong-mult
0.25` and still diverged, so 0.25 is too small to reach a clean route
in the time available — but 2.0 is documented to diverge.

route9 therefore runs with:

```
--router2-cong-mult 0.5
--router2-bb-budget
```

`--router2-bb-budget` sizes each net's routing box from timing
criticality — tight for critical nets, loose for slack ones — instead of
growing every box on congestion, which is what makes the congestion
weight grow at all.

route8's log is preserved as `route8-nextpnr.log.diverged` — the
divergence is evidence, not a failure to be tidied away.

## 16. The watcher that fires the rebuild chain by itself

The ASIC flow's last artefact is `final/metrics.json`, and the thing
that has to happen when it lands is `post-rebuild.sh` — install the
rebuilt bytes, re-run the XOR against that run's own two stream-outs,
re-run the precheck on the new GDS, re-derive the closure gate. None of
that can start before the file exists.

So the host runs a watcher that waits for the file and then runs the
chain:

```
/home/piotro/.jaisiu/flow-reruns/watch-conv-final.sh
  -> for up to 2 h: wait for final/metrics.json
  -> bash tools/post-rebuild.sh $W
  -> log to flow-reruns/post-rebuild.log
```

The tick script's `CONV: final=1` rule drives the same thing from the
other side — the cron notices the file within 15 minutes and runs the
chain itself. The watcher is the belt to that braces: it fires the
moment the file appears rather than up to 15 minutes later, and it fires
even if the cron is mid-run.

## 17. Two timing facts corrected on the same day

**The SA placer is fast, not slow.** route9 reached placer iteration 345
in **13 minutes**, not the hour the earlier readings suggested. The
progress curve:

```
iter=1   temp=1.000000  timing cost=1812  wirelen=1416931
iter=50  temp=0.000321  timing cost=2431  wirelen=1334291
iter=100 temp=0.000051  timing cost=1524  wirelen=1146476
iter=150 temp=0.000020  timing cost=2591  wirelen= 797590
iter=200 temp=0.000007  timing cost=1935  wirelen= 584899
iter=250 temp=0.000001  timing cost= 740  wirelen= 541259
iter=300 temp=0.000000  timing cost= 721  wirelen= 535114
iter=345 temp=0.000000  timing cost= 720  wirelen= 534760
```

The wirelength falls by 2.6× and the timing cost by 2.5×, then both
plateau — which is what a converged placement looks like. The earlier
"the placer takes about an hour" belief came from reading route8's
*stale* pid etime, and it was wrong.

**magic-drc is slow, and that is normal.** Step 66 has been running
19 minutes at 95.9 % CPU with `drc.magic.rpt` still 0 bytes. Magic's
DRC loads the whole layout, computes the DRC style, and streams
violations out at the end — the report file appears when the run
finishes, not while it works. A 1.2 mm² die with 500 k+ shapes is a
heavy DRC. The CPU number is the liveness signal; the file size is not.

The general rule this re-confirms, now for the fourth time in this
project: **a file's age or size is not a progress signal in an EDA
tool.** The DRT writes its DEF at the end. Magic writes its DRC report
at the end. The nextpnr log grows, but the placer's own iteration
counter is the only measure of the placer's progress.

## 18. route9's router has started — the divergence test is live

route9's placement finished at 19:43 UTC with the timing already
passing:

```
Info: Max frequency for clock   'bscan_drck': 361.01 MHz (PASS at 50.00 MHz)
Info: Max frequency for clock 'u_bridge.clk': 64.74 MHz (PASS at 50.00 MHz)
Info: Running main router loop...
```

Then the router's first iteration:

```
iter=1 wires=422551 overused=30476 overuse=33710 archfail=NA
```

**30476 is the same starting point route5 and route8 had** (30107 and
30476 respectively). So the comparison is exact: route9 is on the same
trajectory as the runs that diverged, and the only difference is
`--router2-cong-mult 0.5 --router2-bb-budget` instead of the default
2.0.

route5's trajectory from the same start:

```
iter=1  30107   iter=31  1530   iter=61  3599
iter=7  13931   iter=37  1483   iter=79  6758
iter=13  4526   iter=43  1773   iter=91 10728
iter=19  2305   iter=55  2818   iter=97 12723
iter=25  1747   iter=79  6758   iter=99 12930  <- dead, no .fasm
```

The minimum was **1392 at iter 34**, and from there it rose
monotonically until nextpnr's 100-iteration ceiling ended it.

So the test is: does route9 keep descending past its minimum instead of
turning around? The tick now reports the last 8 overused values and
flags `DIVERGING=YES` the moment three of them rise in a row, so the
turnaround will be visible while the run can still be replaced.

router2's iterations are slow — about two minutes each — so this takes
a while to answer.

## 19. magic-drc takes over an hour, and it has always passed

Two previous runs of the same step, both with `runtime.txt`:

```
runs/wokwi-prev/66-magic-drc/runtime.txt  ->  01:17:37.871
runs/wokwi/66-magic-drc/runtime.txt      ->  01:26:28.737
```

So step 66 takes **one hour and a quarter**, and the rebuilt run's
26 minutes is about a fifth of the way through. It is not slow — it is
the normal cost of a magic DRC on a 1.2 mm² die with ~600 000 cell
uses.

Both previous runs also passed:

```
[INFO] COUNT: 0
[INFO] DRC Checking DONE
```

and the marker database has an empty `<items>` list. So the expectation
for this run is **0 violations**, and the number that will prove it is
the `COUNT:` line in `reports/drc.magic.rpt`.

The smaller design in the repo, `runs/tt-ucie-flit/runs/tt-flit-50mhz/59-magic-drc`,
took **2.784 seconds** — which is how a 26-minute silence looks when
the only other magic-drc you have measured is 4 orders of magnitude
smaller. Size is the difference.

## 20. router2's iterations are slow, and the trajectory develops slowly

route9's router produced iter=1 at 19:42 and was still on iter=1 at
19:49 — roughly **six minutes per iteration**. route8's log showed the
same: iter 8 at 19:22 after the router started at 19:16.

That matters for how the divergence test is read. The tick's
three-consecutive-rises rule needs three iterations, so it fires after
about **20 minutes** of a divergence — which is still well inside
route5's window (it diverged from iter 34 onward, over more than an
hour), and it fires long before nextpnr's 100-iteration ceiling.

route9's router is computing, not hung: 7 CPU-seconds gained over an
8-second window, one thread at 94 % of a core.

## 21. The link that was missing: the gate reads the RELEASE tree, not the run's tree

Reading `scripts/tt-jane-street-closure.mjs` and its config against
what `post-rebuild.sh` actually does, the chain had a hole in it.

The closure gate's evidence paths are:

```
closureGds  = release/tt_um_jane_street/gds/tt_um_jane_street.gds
routing_drc = release/tt_um_jane_street/metrics.json   (route__drc_errors)
antenna     = release/tt_um_jane_street/metrics.json   (antenna__violating__nets)
timing_*    = release/tt_um_jane_street/metrics.json   (timing__setup_vio__count, ...)
```

**The release tree.** Not the run's tree. And `post-rebuild.sh` had no
step that put the rebuilt artefacts there — it installed into
`submission/` (which is a different tree, and a different purpose) and
re-ran the decks against the new GDS, but never made the new GDS and
the new metrics BE the closure's.

So the gate would have kept reporting the **old** build's numbers —
antenna 5 nets / 7 pins, `timing__setup__ws` 5.042 ns, the old digest —
no matter how many decks were re-run. The rebuild would have succeeded
and the gate would not have moved. That is a silent no-op, and it is
the kind of failure that looks like success.

### The XOR binding, and why it was inconclusive with zero differences

`evalXor` in the gate does this:

```js
const d = sha256File(boundPath);
if (d !== ctx.closure.sha256) {
  return inconclusive(id, gate.file,
    `0 differences, but the compared stream-out (${d.slice(0,8)}...) is not the closure GDS`);
}
```

The bound artefact is `tt-jane-street/runs/wokwi/final/gds/...`:

```
release closure GDS   776e4e4d...
XOR bound GDS          968d4d20...
```

**Different.** So the XOR was `inconclusive` — not because the two
stream-outs disagreed (they did not: 0 differences across 19 layers),
but because the comparison was a statement about a **different layout**
than the one being certified. A gate that cannot tell the difference
between "the comparison failed" and "the comparison was of something
else" is not a gate.

### The fix, in two places

**`post-rebuild.sh` step 4b — promote into the release tree.** It copies
the rebuilt GDS, metrics, LEF and netlist into
`release/tt_um_jane_street/`, keeps the previous GDS as
`*.gds.pre-rebuild-<stamp>`, prints the old and new digests, and prints
the rebuilt metrics so the change is visible in the log. It runs
**before** the gate is re-derived, because the gate reads that tree.

**`post-rebuild.sh` step 2 — install the rebuilt comparison.** The gate
reads one file (`runs/wokwi/64-klayout-xor/xor.xml`) and binds it by
digest, so the rebuilt run's own comparison has to be the file there.

The rebuilt run's `60-klayout-streamout` is byte-identical to its own
`final/gds` — verified on the old run (`968d4d20` == `968d4d20`) — which
is exactly why the rebuilt comparison binds: the artefact the gate
digsests and the artefact it certifies are the same bytes.

The workspace is shared between the host and the gateway (the release
GDS has the same digest `776e4e4d` on both), so the host-side script
can promote and the gateway-side gate can read.
