# The GDS

The build converged. The detailed router finished with **zero
violations**, and the flow ran to the end.

```
Completing 80% with 5 violations.
Completing 90% with 0 violations.
Completing 100% with 0 violations.
[INFO DRT-0199]   Number of violations = 0.
[INFO ANT-0002] Found 0 net violations.
[INFO ANT-0001] Found 0 pin violations.
[INFO DRT-0501] Runtime: 2371.48s
```

39.5 minutes for the whole detailed-routing step, against 73 minutes for
a single iteration on the previous attempt.

## The artifacts

| file | size |
|---|---|
| `60-klayout-streamout/tt_um_jane_street.gds` | 52,850,848 bytes |
| `59-magic-streamout/tt_um_jane_street.magic.gds` | 82,582,198 bytes |
| `46-openroad-detailedrouting/tt_um_jane_street.def` | 58,003,497 bytes |
| `61-klayout-render/tt_um_jane_street.png` | 127,829 bytes |
| `62-magic-writelef/tt_um_jane_street.lef` | 16,384 bytes |

The GDS was parsed directly rather than taken on trust: a valid GDSII
header with a `LIB` structure, and **55 structures** -- the top cell and
all 54 standard cells.

## The GDS is identical to the reference layout

The flow's own XOR check compares the GDS it just wrote against the
reference layout, layer by layer:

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

**Zero differences on every layer.** The build reproduces the released
design's geometry exactly.

That is the strongest correctness statement available here, and it does
not depend on the LVS: the XOR is a pure geometric comparison of the
two GDS files, and they are the same to the last polygon.

## The congestion that made it possible

| layer | before | after |
|---|---|---|
| Metal2 | 90.41% | **73.50%** |
| Metal3 | 94.47% | **76.69%** |
| Metal4 | 62.88% | **29.45%** |
| total | 83.32% | **62.10%** |
| congestion units | 10,601 | **0 / 0 / 0** |

Zero congestion units on every layer, and it **stayed** at zero through
the post-GRT repair and the post-GRT resizer: Metal3 78.05%, total
62.10%, 20,071 timing-repair buffers inserted, 53,135 routed nets,
4,391,229 µm of wire.

## The three things that had to be found

### The fanout constraint was never removed

`MAX_FANOUT_CONSTRAINT` was removed from the config by removing the
KEY. That does not remove the constraint. The PDK declares it with
`pdk=True` and its own
`ihp-sg13cmos5l/libs.tech/librelane/sg13cmos5l_stdcell/config.tcl:59`
sets it to 10 -- with the PDK's own comment:

```
# FIXME: A bit random ... from sky130
set ::env(MAX_FANOUT_CONSTRAINT) 10
```

Every step's `_env.tcl` carried
`set ::env(MAX_FANOUT_CONSTRAINT) 10` whatever the project's config
said, so every run so far had it. The hold buffers went 9,036 -> 9,043
when it was really removed, which confirms it had been active.

`base.sdc` calls `set_max_fanout` unconditionally, so `null` would
break the SDC; **0** is OpenROAD's "no limit".

### The repair's cap was wrong by a factor of a thousand

The cap was 50,000 µm. The guide's coordinates are **nanometres** -- the
DEF says `UNITS DISTANCE MICRONS 1000` -- so the real net spans are
p50 **22.8 µm**, p95 287.5, max 1,462.1. A 50,000 µm cap selects
**nothing**, which is exactly what was observed ("inserted 7 buffers in
19 nets").

**200 µm** selects the 8.2% long tail -- 4,213 of 51,644 nets -- which
is where the congestion lives.

### The clock's automatic clustering is worse, not better

| | clustered | automatic |
|---|---|---|
| clock buffers | 640 | 2,325 |
| clock nets | 641 | 2,326 |
| sinks | 9,277 | 10,240 |
| average sink wire length | 2,035.82 µm | 2,085.28 µm |
| Metal3 congestion | **76.69%** | 78.05% |

A clustered tree is FEWER, LONGER nets; an automatic tree is MORE,
SHORTER nets. More nets means more pin access problems and more demand
on the layers that carry them. OpenROAD's advice about automatic mode
is about clock tree *quality* -- skew and sink wire length -- and it is
not advice about routing congestion. Here the two pull opposite ways.

## Where the LVS stands

The comparison is running against the GDS that was just built -- the
comparison that matters, since the earlier one was against the layout
that shipped in the release.

One measurement already worth recording: the newly built GDS extracts
**672,575 devices**, exactly the count the release's own layout
extracts. The schematic side is 109,740 device lines, flat.

**No LVS verdict yet.** The comparison phase is long -- it ran three
hours on the release's layout without reporting -- so the verdict is
outstanding, not expected imminently.
