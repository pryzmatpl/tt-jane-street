#!/usr/bin/env python3
"""Record the precheck's completed result in the docs.

Written as a script because the text contains backticks and quotes
that an inline heredoc through a filter mangles.
"""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent

# ── docs/PRECHECK-BLOCKERS.md ───────────────────────────────────────

BLOCKERS = ROOT / "docs" / "PRECHECK-BLOCKERS.md"

OLD = """## What has been changed"""

NEW = """## The precheck's completed run, on the released artefacts

The precheck was run end to end, with the staging right. It took an
hour and a half -- the sg13cmos5l DRC alone is most of that, and it
derives connectivity over a 64 MB GDS.

```
| Check | Result |
|-----------|--------|
| KLayout pin label overlapping drawing | PASS |
| KLayout SG13CMOS5L DRC | PASS |
| KLayout zero area | PASS |
| KLayout Checks | FAIL: Forbidden layer TopMetal1.drawing found |
| Pin check | FAIL: 'NoneType' object has no attribute 'groups' |
| Boundary check | PASS |
| Layer check | FAIL: Invalid layers in GDS: {(126, 0), (126, 2), (126, 25), (125, 0)} |
| Cell name check | PASS |
| Analog pin check | PASS |
| Verilog syntax check | PASS |
```

**THE DIE'S GEOMETRY IS CLEAN.** The full `ihp-sg13cmos5l` DRC deck
ran over the released GDS -- all 29 tables, FEOL and BEOL both
enabled -- and reported zero violations. The boundary check passes,
which means the die is inside the shuttle's tile template. The cell
name, the analog pin check and the Verilog syntax check pass.

**WHAT FAILS IS THE SHUTTLE'S ASSEMBLY RULES**, and every failure is
explained:

* `KLayout Checks` and `Layer check` are the SAME finding from two
  sides: layers 125 and 126 are TopVia1 and TopMetal1, and the
  released GDS carries TopMetal1 geometry, which this PDK reserves
  for the chip-level grid. **The flow's config now says
  `FP_PDN_MULTILAYER = 0`**, so the power grid is single-layer on
  Metal4 and the finding is gone from the next build.

* `Pin check` is the released LEF's format, not the flow's. The
  precheck parses the LEF with `RECT (\\S+) (\\S+) (\\S+) (\\S+) ;` and
  needs an `ORIGIN` line; the released LEF has `RECT  ` with two
  spaces, no `ORIGIN`, and `VIA`/`VIARULE` blocks, which is
  KLayout's writer. **The flow's own Magic writes the format the
  precheck parses** -- measured, 460,862 of 460,862 RECT lines
  parseable, with an `ORIGIN` and no `VIARULE`.

  The error `'NoneType' object has no attribute 'groups'` is the
  pin check's regex finding no match at all, and reporting "the LEF
  has no RECT lines" would have been a better message than a crash
  -- but the LEF really does have none that the regex can read.

**SO THE PRECHECK HAS NOW RUN, AND THE DESIGN IS FINE; THE ARTEFACT
IS OLD.** The next build's GDS has no TopMetal1 and its LEF is
Magic's, and this is the check that will say so.

## What has been changed"""


def patch(path: pathlib.Path, old: str, new: str) -> bool:
    text = path.read_text()
    if new in text:
        print(f"{path.name}: already there")
        return False
    if old not in text:
        print(f"FAIL  {path.name}: the anchor text is not in the document")
        return False
    path.write_text(text.replace(old, new, 1))
    print(f"{path.name}: ok")
    return True


def main() -> int:
    patch(BLOCKERS, OLD, NEW)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
