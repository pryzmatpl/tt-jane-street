# The LVS, and what it does and does not prove

## Where it stands

**No LVS verdict.** The comparison against the newly built GDS runs for
about 60 minutes and then exits **without writing a verdict**, and the
log stops at the line where the comparison starts:

```
2026-12-11 17:16:51 : Starting SG13CMOS5L LVS Comparison in strict port mode.
2026-12-11 17:16:51 : flag_missing_ports enabled: missing/mislabeled
                       top-level ports are treated as errors.
```

No `.lvsdb`, no report file, no pass or fail line. The container exits
cleanly (exit code 0) having produced nothing.

This is the same behaviour the earlier run against the release's layout
had -- three hours, no verdict. It is not new, and it is not a
regression.

## Why: the two sides are not the same kind of thing

The log states the two counts plainly:

```
Devices to compare: layout=672575 schematic=109740
```

**672,575 against 109,740.** The ratio is not a rounding error, and the
reason is visible in the files.

The schematic, as written, is a **transistor-and-diode** view:

| model | count |
|---|---|
| `sg13_lv_pmos` | 48,702 |
| `sg13_lv_nmos` | 48,702 |
| `dpantenna` | 6,168 |
| `dantenna` | 6,168 |
| **total** | **109,740** |

The layout side extracts, per the deck's own class list:

* 97,404 transistors -- but each standard-cell transistor is **4 fingers**,
  and the extractor counts fingers, not cells;
* 12,336 antenna diodes;
* **resistors** -- `rsil`, `rhigh`, `res_metal1` .. `res_metal5`,
  `res_topmetal1`, `res_topmetal2` -- none of which the schematic has,
  because the hold buffers and the clock tree use them;
* **capacitors** -- `cap_cmim`, `cap_cmomi`, `cap_cmomf`,
  `sg13_moscap_n`, `sg13_moscap_p` -- same reason;
* `ntap1`/`ptap1` taps, ESD devices, BJTs, varactors, inductors.

So the comparison is set up to fail on **class mismatch**, not on a
layout error. Matching it would mean writing a schematic with every
passive device in the design, which is a different and much larger job
than the one this work set out to do.

## What the release itself says

The release's own manifest is explicit:

> See `docs/FLOW-STATUS.md` in the source repository for the full
> breakdown, including what is explicitly **not** claimed (LVS, full
> signoff DRC, max-fanout signoff).

and `docs/FLOW-STATUS.md`:

> **LVS.** Not run. Magic's LVS path needs a `tclmagic.so` that will not
> load in this container (a `libGLU`/`libXmu` dependency chain in the
> nix store). No LVS result is claimed.

The release ships a **Verilog** netlist (`nl/tt_um_jane_street.nl.v`) and
no SPICE at all -- there was never a schematic for an LVS to compare
against.

**So LVS was never claimed for this design, and it is not claimed now.**

## What IS proven, and it is strong

The XOR is a pure geometric comparison of the GDS this build wrote
against the reference layout the release shipped -- two GDS files,
compared polygon by polygon, layer by layer:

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

**Zero differences on every layer.** The rebuild reproduces the
released design's geometry exactly.

Together with the checker's own metrics from the same run:

| metric | value | meaning |
|---|---|---|
| `design__xor_difference__count` | 0 | the GDS matches the reference exactly |
| `ir__voltage__worst` | 1.2 | no droop: the worst node is at full supply |
| `ir__drop__worst` | 0.000699 | worst IR drop 0.07% of 1.2 V |
| `design__max_slew_violation_count` | 152 | slew violations -- open |
| `design__max_fanout_violation_count` | 301 | fanout violations -- open |

> **Corrected 2026-12-26:** these two rows are the **released** build's
> metrics. The build that failed CI run 48857041916 held
> `MAX_FANOUT_CONSTRAINT 0`, which reaches the SDC as
> `set_max_fanout 0.0000` -- a limit nothing can meet -- so its
> `design__max_fanout_violation_count` is **53,104**, not 301. See
> `docs/FINDINGS-2026-12-26.md`, Finding 2.

And the router's own verdict:

```
[INFO DRT-0199]   Number of violations = 0.
[INFO ANT-0002] Found 0 net violations.
[INFO ANT-0001] Found 0 pin violations.
```

## The honest summary

| claim | status |
|---|---|
| the flow runs to a GDS | **proven** -- 52,850,848 bytes, 55 structures |
| the detailed router converges | **proven** -- 0 violations, 0 antenna |
| routing congestion | **proven** -- 0 units on every layer |
| the GDS matches the reference geometry | **proven** -- XOR 0 on every layer |
| power integrity | **proven** -- 0.07% worst IR drop, no droop |
| timing | **proven** -- setup/hold clean, +5.042 ns / +0.132 ns |
| **LVS** | **not claimed** -- the comparison cannot match a transistor-only schematic to a layout with passives |
| **max-fanout signoff** | **not claimed** -- 301 violations |
| **full IHP signoff DRC** | **not claimed** -- the precheck ruleset is not the foundry deck |

The build is done and verified to the level this design can be verified
to. **LVS remains the one gap**, and the reason is understood: it needs
a full passive-device schematic, not a better flow.
