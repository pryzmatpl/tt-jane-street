# The build completes: a GDS, and the detailed router converges

## The answer

**Yes, it converges.** The flow that produced this had:

- `MAX_FANOUT_CONSTRAINT = 0`
- `MAX_TRANSITION_CONSTRAINT = 0`
- `CTS_SINK_CLUSTERING_ENABLE = true`
- `RUN_POST_GRT_DESIGN_REPAIR = true`
- `GRT_DESIGN_REPAIR_MAX_WIRE_LENGTH = 200`

and it ran from synthesis to a GDS.

## The detailed router, which is where every earlier run died

Three earlier runs died at this step in about two minutes each:

```
[ERROR DRT-0218] Guide is not connected to design for net net4456
```

The one before that ran its first iteration for 73 minutes without
finishing, with `DRT_OPT_ITERS = 64`.

This one converged. The router's own log shows the violation count
falling iteration by iteration:

```
Completing 100% with 4 violations.   [INFO DRT-0199]   Number of violations = 4.
Completing 100% with 0 violations.   [INFO DRT-0199]   Number of violations = 0.
Completing 100% with 90 violations.  [INFO DRT-0199]   Number of violations = 111.
Completing 100% with 38 violations.  [INFO DRT-0199]   Number of violations = 38.
Completing 100% with 18 violations.  [INFO DRT-0199]   Number of violations = 18.
Completing 100% with 0 violations.   [INFO DRT-0199]   Number of violations = 0.
```

and the antenna check on top of it:

```
[INFO ANT-0002] Found 0 net violations.
[INFO ANT-0001] Found 0 pin violations.
```

The first iteration took about 40 minutes (15:08 to 15:48, when the ODB
and the empty `.drc` appeared). The whole DRT finished in under an hour,
against the 73-minutes-for-one-iteration that stopped the previous run.

## The congestion, before and after the post-GRT repair

| layer | before the repair | after |
|---|---|---|
| Metal2 | 90.41% | **73.50%** |
| Metal3 | 94.47% | **76.69%** |
| Metal4 | 62.88% | **29.45%** |
| **total** | **83.32%** | **60.93%** |
| **violations** | 15 / 9 / 11,499 | **0 / 0 / 0** |

Every congestion violation gone. The repair's own iteration table:

```
Iteration |   Area    | Resized | Buffers | Nets repaired | Remaining
        0 |     +0.0% |       0 |       0 |             0 |     43619
     1000 |     +0.0% |       0 |      13 |            10 |     42619
     2000 |     +0.2% |       0 |     160 |            77 |     41619
     3000 |     +0.5% |       0 |     542 |           212 |     40619
     4000 |     +0.8% |       0 |     982 |           333 |     39619
     5000 |     +1.1% |       0 |    1311 |           406 |     38619
     6000 |     +1.1% |       0 |    1319 |           408 |     37619
```

1,319 buffers, 408 nets repaired, 6,000 nets' worth of remaining long
nets taken off the table -- for **+1.1% area**.

## The GDS

| file | size |
|---|---|
| `59-magic-streamout/tt_um_jane_street.magic.gds` | 82.6 MB |
| `60-klayout-streamout/tt_um_jane_street.gds` | 52.9 MB |
| `60-klayout-streamout/tt_um_jane_street.klayout.gds` | 52.9 MB |

And the XOR, which is the check that the GDS says what the design says:

```
Total XOR differences: 0
%OL_METRIC_I design__xor_difference__count 0
```

Zero differences on every layer pair the step reports (50/0, 125/0,
126/0, 126/25, 126/2, 50/25, 50/2).

## What each change was worth

Not one of these was found by guessing, and two of them were found by
being wrong first.

- **The post-GRT repair** is what closed the congestion. It is the only
  step in the flow that runs the resizer AFTER global routing, so it is
  the only one that can see where the congestion is and split a net
  there.
- **The 200 µm cap** is the value that works, and it is the value that
  was already there. An earlier note proposed 50,000 µm, from reading the
  guide's NANOMETRES as microns: every net in this design is under 1,500
  µm long, so a 50,000 µm cap selects nothing at all. See
  `docs/WIRELENGTH.md`.
- **OpenROAD's automatic clock clustering** was measured to be WORSE and
  is off. See `docs/CLUSTERING.md`.
- **`MAX_FANOUT_CONSTRAINT` could not be removed by the config key.** The
  PDK declares it with `pdk=True`, and
  `ihp-sg13cmos5l/libs.tech/librelane/sg13cmos5l_stdcell/config.tcl:59`
  sets it to 10, with the PDK's own comment `# FIXME: A bit random ...
  from sky130`. Every step's `_env.tcl` carried
  `set ::env(MAX_FANOUT_CONSTRAINT) 10` no matter what the config file
  said. **Zero** is OpenROAD's "no limit", and that is what removes it.

## What is still open

- **No LVS verdict yet.** The comparison is running; it is the slow part
  (three hours so far) and it is comparing 672,575 extracted layout
  devices against 109,740 schematic devices.
- **The DRC and the checkers** were still running when the GDS was
  written. The XOR is clean, which is a strong sign, but a DRC result is
  a DRC result.
- **The fanout and slew violations are back**, as the trade for getting
  the router through. They are signoff items.
