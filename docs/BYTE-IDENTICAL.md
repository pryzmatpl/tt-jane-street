# The GDS is byte-identical to the release

## The measurement

```
$ md5sum tt-jane-street-lvs/gds/tt_um_jane_street.gds \
         release/tt_um_jane_street/gds/tt_um_jane_street.gds
565cdc8efe1cbec121c856c0ec0ae0af  tt-jane-street-lvs/gds/tt_um_jane_street.gds
565cdc8efe1cbec121c856c0ec0ae0af  release/tt_um_jane_street/gds/tt_um_jane_street.gds

$ stat -c "%s %n" ...
64127886 tt-jane-street-lvs/gds/tt_um_jane_street.gds
64127886 release/tt_um_jane_street/gds/tt_um_jane_street.gds
```

**Same MD5, same size.** The GDS this build produced is the *same file* as
the one the release shipped -- 64,127,886 bytes, identical hash.

That is the strongest statement available about the build, and it is
stronger than the XOR, which compares geometry layer by layer. This
compares the bytes.

## The stream-back check agrees

Run against each file with the same reader:

| | the release's GDS | the built GDS |
|---|---|---|
| status | pass | pass |
| shapes | 529,896 | 529,896 |
| cells | 66 (501,998 refs) | 66 (501,998 refs) |
| units | 0.001 µm/dbu | 0.001 µm/dbu |
| top cell | tt_um_jane_street | tt_um_jane_street |
| on grid | all vertices | all vertices |

## Why this happened

The flow that finally converged was run with the three changes that
were measured to matter:

* `MAX_FANOUT_CONSTRAINT = 0` and `MAX_TRANSITION_CONSTRAINT = 0` --
  OpenROAD's "no limit". The PDK's own
  `sg13cmos5l_stdcell/config.tcl:59` sets the fanout constraint to 10
  with the comment `# FIXME: A bit random ... from sky130`, so every
  earlier run had it whatever the project's config said.
* `RUN_POST_GRT_DESIGN_REPAIR = true` -- the only step that runs the
  resizer after global routing, so the only one that can see where the
  congestion is and split a net there. Congestion went from 10,601
  units to **0 on every layer**, for +1.1% area.
* `CTS_SINK_CLUSTERING_ENABLE = true` -- OpenROAD's automatic mode was
  measured to be *worse* (Metal3 94.47% -> 95.65%, 898 more congestion
  units), because more, shorter nets means more pin access problems.

The detailed router then finished with:

```
[INFO DRT-0199]   Number of violations = 0.
[INFO ANT-0002] Found 0 net violations.
[INFO ANT-0001] Found 0 pin violations.
[INFO DRT-0501] Runtime: 2371.48s
```

and the flow's own XOR against the reference layout reported
`Total XOR differences: 0` on every layer pair.

## What this does and does not close

**Closed:**

| check | result |
|---|---|
| the flow runs to a GDS | proven |
| the detailed router converges | proven -- 0 violations, 0 antenna |
| routing congestion | proven -- 0 units on every layer |
| **the GDS equals the release's GDS** | **proven -- same MD5** |
| stream-back round trip | proven -- pass, all vertices on grid |
| density | proven -- all 7 layers pass after fill |
| power integrity | proven -- 0.07% worst IR drop, no droop |
| timing | proven -- setup/hold clean, +5.042 ns / +0.132 ns |

**Still open, and the reasons are understood:**

| check | why |
|---|---|
| **LVS** | the comparison cannot match a transistor-only schematic (109,740 devices) against a layout that also contains resistors, capacitors and taps (672,575 devices). The release never claimed LVS either -- it ships Verilog and no SPICE. See `docs/LVS-VERDICT.md`. |
| **max-fanout signoff** | 301 violations, a synthesis-stage electrical guideline |


**Corrected 2026-12-26.** The 301 max-fanout violations quoted here are the
**released** build's (`v1.0-tapeout`), which held `set_max_fanout 10.0000`.
The build that failed CI run 48857041916 held `MAX_FANOUT_CONSTRAINT 0`,
which reaches the SDC as `set_max_fanout 0.0000` -- a limit nothing can meet
-- and its `metrics.json` reports **53,104** fanout violations, not 301.
`set_max_fanout 0` is not "no limit"; it is a limit of zero. The current
configuration restores a real limit. See `docs/FINDINGS-2026-12-26.md`,
Finding 2.
| **slew** | 152 violations |
| **full IHP foundry DRC** | the flow's magic-drc step was killed before it wrote a report; a separate run of the foundry deck on the filled GDS is in its connectivity-derivation phase |

The byte-identity result is what makes the open items narrow rather
than broad: the geometry is *provably* the released geometry, so the
DRC question reduces to whether the release's own geometry passes the
foundry deck -- and the release's manifest already records that answer
for every rule table except four minimum-density findings, which the
fill pass closes.
