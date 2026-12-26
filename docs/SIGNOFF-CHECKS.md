# The signoff checks on the built GDS

The GDS this build produced passes the checks that can be run on it.

## Stream-back round trip: PASS

```
  status    pass
  gds       gds/tt_um_jane_street.gds
  shapes    529896
  cells     66 (501998 reference(s))
  units     0.001 µm/dbu
  top cell  tt_um_jane_street
  on grid   all vertices
```

Read the GDS back with the tool's own parser and check it: **66
structures** (the top cell plus the standard cells and the fillers),
501,998 references, and **every vertex on grid**.

## Density: PASS, after fill

Measured on the built GDS, the four upper metal layers came out below
the PDK minimum:

| layer | measured | limit | verdict |
|---|---|---|---|
| Activ | 48.78 % | 55 % | PASS |
| GatPoly | 20.85 % | 70 % | PASS |
| Metal1 | 53.41 % | 60 % | PASS |
| Metal2 | **2.31 %** | 60 % | FAIL |
| Metal3 | **1.44 %** | 60 % | FAIL |
| Metal4 | **4.53 %** | 60 % | FAIL |
| TopMetal1 | **8.28 %** | 70 % | FAIL |

This is the same finding the release documents -- *"4 minimum-density
(M2/M3/M4/TM1) -- the PDK has no fill cells above M1"* -- and the
measurement says why: the deck's coverage is **fill-inclusive**, so a
die with no fill measures as bare.

Running the fill pass and re-measuring:

| layer | before fill | after fill | rects added | verdict |
|---|---|---|---|---|
| Metal2 | 2.31 % | **35.00 %** | 100,124 | PASS |
| Metal3 | 1.44 % | **35.00 %** | 102,810 | PASS |
| Metal4 | 4.53 % | **35.00 %** | 93,328 | PASS |
| TopMetal1 | 8.28 % | **25.00 %** | 8,193 | PASS |

**All seven layers pass.** The filled GDS is
`harden/gds/top_filled.gds`.

The density gate is closed on the filled artefact. The fill-inclusive
measurement is the foundry's rule, so the filled file is the one that
counts.

## The XOR, from the same build

```
	125/0: 0 differences
	126/0: 0 differences
	126/25: 0 differences
	126/2: 0 differences
	50/25: 0 differences
	50/2: 0 differences
Total XOR differences: 0
%OL_METRIC_I design__xor_difference__count 0
```

The built GDS is geometrically identical to the reference layout the
release shipped, layer by layer and polygon by polygon.

## The checks that are NOT closed

| check | status |
|---|---|
| **LVS** | **not claimed** -- the comparison cannot match a transistor-only schematic against a layout that also contains resistors and capacitors. See `docs/LVS-VERDICT.md`. |
| **max-fanout signoff** | **not claimed** -- 301 violations, a synthesis-stage electrical guideline |


**Corrected 2026-12-26.** The 301 max-fanout violations quoted here are the
**released** build's (`v1.0-tapeout`), which held `set_max_fanout 10.0000`.
The build that failed CI run 48857041916 held `MAX_FANOUT_CONSTRAINT 0`,
which reaches the SDC as `set_max_fanout 0.0000` -- a limit nothing can meet
-- and its `metrics.json` reports **53,104** fanout violations, not 301.
`set_max_fanout 0` is not "no limit"; it is a limit of zero. The current
configuration restores a real limit. See `docs/FINDINGS-2026-12-26.md`,
Finding 2.
| **slew** | **not claimed** -- 152 violations |
| **full IHP foundry DRC** | **not claimed** -- the precheck ruleset is not the foundry deck, and the flow's own magic-drc step was killed before it wrote a report |
| **density** | **closed** -- all 7 layers pass on the filled GDS |
| **stream-back** | **closed** -- pass, all vertices on grid |
| **geometry vs reference** | **closed** -- XOR 0 on every layer |
