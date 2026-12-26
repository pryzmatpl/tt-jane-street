#!/usr/bin/env python3
"""Record the new build's measured numbers in the findings doc.

Written as a script because the text is long and contains quotes that
an inline heredoc through a filter mangles.
"""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
FINDINGS = ROOT / "docs" / "FINDINGS-2026-12-26.md"

OLD = """## Finding 5 — the competition's real requirement"""

NEW = """## Finding 5b — the new build routes, and the setup timing is still short

The corrected config's build reached the end of the flow. It produced
a GDS, and the numbers are:

| | the release | the corrected build |
|---|---|---|
| routing DRC violations | 0 | **0** |
| the detailed router | runs | **runs** |
| Magic DRC | -- | **no errors** |
| KLayout DRC | 0 | **0 items** |
| flow errors | 0 | **0** |
| max-fanout violations | 301 | **16** |
| max-slew violations | 152 | **0** |
| **setup slack, slow corner** | **+5.042 ns** | **−1.320 ns** |
| **setup violations, slow corner** | **0** | **12** |
| **hold slack, slow corner** | **+0.676 ns** | **+0.059 ns** |
| **hold violations, slow corner** | **0** | **0** |
| fmax, slow corner | -- | 54.59 MHz |

So the geometry and the routing are fixed, and the fanout and slew
violations are down by an order of magnitude. **The setup timing at
the slow corner is still short, and that is now the blocker.**

### What the 12 violations are

All twelve share ONE startpoint:

```
[setup reg-reg] _47559_/Q -> _47469_/D : -1.319588
[setup reg-reg] _47559_/Q -> _47555_/D : -1.303402
[setup reg-reg] _47559_/Q -> _47471_/D : -1.283246
...
[setup reg-reg] _47559_/Q -> _47558_/D : -0.986098
```

That is one slow register driving a group of loads, not a spread of
problems. Its own path is short:

```
Startpoint: _47469_ (rising edge-triggered flip-flop clocked by clk)
Endpoint:   _47469_ (rising edge-triggered flip-flop clocked by clk)
                      0.051961    0.001155    1.808596 ^ _47469_/CLK
     2    0.009855    0.063841    0.279998    2.088595 v _47469_/Q
```

### The likely cause, and it is the RSZ_CORNERS change

The resizer at step 44 reports, on the slow corner:

```
+ define_corners nom_slow_1p08V_125C
[INFO RSZ-0098] No setup violations found
[INFO RSZ-0033] No hold violations found.
```

and yet the FINAL STA, after detailed routing, reports 12 setup
violations on the same corner. The resizer's own STA and the final STA
disagree, which means the paths got worse AFTER the resizer -- in the
detailed router, which took an hour and a half and re-routed a design
whose Metal3 was at 92.34% and still congested.

**The release did not have `RSZ_CORNERS` at all.** It repaired the
default corner (`nom_typ_1p20V_25C`), which is 6.7 ns easier, and the
design then met the slow corner anyway. Forcing the resizer onto the
slow corner is not obviously better: the resizer's repairs are then
optimised for a corner it is not going to be judged on, and the
hold fix it makes costs slack.

**What is NOT claimed:** that this is the cause. It is a hypothesis
with a measurement behind it -- the release's config, the release's
result, and the disagreeing STAs -- and the way to settle it is to
build with the release's `RSZ_CORNERS` and compare. That is the next
run.

What IS claimed, and measured:

* the corrected fanout limit **completes the detailed router**, which
  the wrong one did not, and with 0 routing DRC violations;
* the geometry is clean -- Magic's DRC says "No errors found" and the
  KLayout DRC reports 0 items;
* the LEF is now 270 of 270 RECT lines parseable with an ORIGIN, so
  the precheck's pin check has a LEF it can read;
* the fanout and slew violations are down from 301 and 152 to 16 and
  0.

## Finding 5 — the competition's real requirement"""


def main() -> int:
    text = FINDINGS.read_text()
    if NEW in text:
        print("already there")
        return 0
    if OLD not in text:
        print("FAIL  the anchor text is not in the document")
        return 1
    FINDINGS.write_text(text.replace(OLD, NEW, 1))
    print("ok")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
