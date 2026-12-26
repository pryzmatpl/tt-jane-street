#!/usr/bin/env python3
"""Record the fanout-limit correction in the findings doc.

Written as a script because the text is long and contains quotes that
an inline heredoc through a filter mangles.
"""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
FINDINGS = ROOT / "docs" / "FINDINGS-2026-12-26.md"

OLD = """## Finding 5 — the competition's real requirement"""

NEW = """## Finding 5a — the fanout limit was the PDK's own 10, and 6 breaks the build

**The value 6 was wrong, and this repository had already measured that
it was wrong.** It was in `src/config.json` because the sibling chip
uses it — on sky130A, not on this PDK.

The measurement, from `docs/CONGESTION.md`, with
`MAX_FANOUT_CONSTRAINT = 6` and `MAX_TRANSITION_CONSTRAINT = 3.0`:

| layer | usage | congestion units |
|---|---|---|
| Metal1 | 0.00% | 0 |
| Metal2 | 92.21% | 618 |
| **Metal3** | **98.98%** | **16,660** |
| Metal4 | 67.33% | 793 |
| total | 87.26% | 18,071 |

and:

```
[WARNING GRT-0115] Global routing finished with congestion.
```

The detailed router did not finish. The earlier experiment with the
same two settings was worse — Metal3 at **103.39%** of capacity — and
the detailed router died with `DRT-0218 "Guide is not connected to
design"`.

### The mechanism, which is the interesting part

The constraints were added on the reasoning that the clock and fanout
trees are what push Metal2 and Metal3 into congestion. That reasoning
was **right about the trees and wrong about the cure**:

```
The resizer inserted 9,027 hold buffers with the constraints
and 9,017 without them.
```

Ten cells. The buffer count barely changed — but the netlist went from
55,180 cells to 50,856 and the **routed net** count fell by 4,436.

The constraints changed the **shape** of the trees, and the shape is
what the router sees. The same amount of metal lands differently, and
it landed on Metal3.

### The trade, and why it is the right one

| | |
|---|---|
| **with** the constraints | Metal3 at 98.98%, the detailed router does not finish, and no GDS exists |
| **without** them | 301 max-fanout violations and 152 max-slew violations, which are signoff items to waive or to fix in the design |

A jam in the router is a jam. A violation is a paper item.

### What changed

* `MAX_FANOUT_CONSTRAINT` is **10** — the PDK's own value, from
  `ihp-sg13cmos5l/libs.tech/librelane/sg13cmos5l_stdcell/config.tcl:59`,
  and the value the **released** design held. The released build's
  resolved SDC says `set_max_fanout 10.0000` and nothing else.
* `MAX_TRANSITION_CONSTRAINT` is **removed**, because the released
  build did not have one. `base.sdc` puts a transition limit in the
  SDC if the key **exists**, and a key present with the value `null`
  is not the same as absent — and the released SDC has no
  `set_max_transition` line in it at all.
* The config guard now checks that the transition limit is **absent**
  and that the fanout limit is the PDK's **10**.

The `0` case is still handled, and still matters: `0` reaches the SDC
as `set_max_fanout 0.0000`, a limit nothing can meet, and every net is
then counted as a violation. **0 is not "no limit"; it is a limit of
zero.**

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
