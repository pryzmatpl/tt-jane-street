#!/usr/bin/env python3
"""Record the measured congestion improvement in docs/CONGESTION.md.

Written as a script because the text is long and contains quotes that
an inline heredoc through a filter mangles.
"""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
DOC = ROOT / "docs" / "CONGESTION.md"

OLD = """## What is NOT claimed"""

NEW = """## The correction, measured

The constraint values were wrong, and the measurement of the correction
is the whole point of this section.

`MAX_FANOUT_CONSTRAINT = 6` and `MAX_TRANSITION_CONSTRAINT = 3.0` gave
this:

| layer | usage | congestion units |
|---|---|---|
| Metal1 | 0.00% | 0 |
| Metal2 | 92.21% | 618 |
| **Metal3** | **98.98%** | **16,660** |
| Metal4 | 67.33% | 793 |
| total | 87.26% | 18,071 |

and the detailed router did not finish.

The **released** design's values — `MAX_FANOUT_CONSTRAINT = 10`, and no
transition limit at all — give this:

| layer | usage | congestion units |
|---|---|---|
| Metal1 | 0.00% | 0 |
| Metal2 | **88.72%** | **102** |
| **Metal3** | **92.34%** | **5,287** |
| Metal4 | 57.56% | 157 |
| total | **80.65%** | **5,546** |

So the correction is worth **6.64 percentage points of Metal3** and
**12,525 congestion units**, and the total wirelength falls from
6,003,151 µm to 5,470,156 µm.

Metal3 is still over 90%, so the global router still reports
`GRT-0115 Global routing finished with congestion` — but the detailed
router can work with it, which is the difference between a GDS and no
GDS. **The flow that follows this measurement reached the detailed
routing step; the flow before it never did.**

The values are now the PDK's own (`ihp-sg13cmos5l/libs.tech/librelane/
sg13cmos5l_stdcell/config.tcl:59` sets `MAX_FANOUT_CONSTRAINT` to 10)
and the released design's, and the configuration guard checks both.

## What is NOT claimed"""


def main() -> int:
    text = DOC.read_text()
    if NEW in text:
        print("already there")
        return 0
    if OLD not in text:
        print("FAIL  the anchor text is not in the document")
        return 1
    DOC.write_text(text.replace(OLD, NEW, 1))
    print("ok")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
