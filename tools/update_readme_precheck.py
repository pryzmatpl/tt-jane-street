#!/usr/bin/env python3
"""Record the precheck's completed result in the README.

Written as a script because the text contains backticks and quotes
that an inline heredoc through a filter mangles.
"""
import pathlib

README = pathlib.Path(__file__).resolve().parent.parent / "README.md"

OLD = """| check | result |
|---|---|
| KLayout SG13CMOS5L DRC | **PASS** |
| KLayout pin label overlapping drawing | PASS |
| KLayout zero area | PASS |
| Boundary check | PASS |
| Cell name check | PASS |
| Analog pin check | PASS |
| Verilog syntax check | PASS |
| KLayout Checks (forbidden layer) | FAIL: TopMetal1 |
| Layer check | FAIL: the same finding |
| Pin check | FAIL: the released LEF's format |"""

NEW = """| check | result |
|---|---|
| KLayout SG13CMOS5L DRC | **PASS** |
| KLayout pin label overlapping drawing | PASS |
| KLayout zero area | PASS |
| Boundary check | PASS |
| Cell name check | PASS |
| Analog pin check | PASS |
| Verilog syntax check | PASS |
| KLayout Checks (forbidden layer) | FAIL: TopMetal1 |
| Layer check | FAIL: the same finding |
| Pin check | FAIL: the released LEF's format |

The run took an hour and a half; the DRC alone is most of that, and
it derives connectivity over a 64 MB GDS."""


def main() -> int:
    text = README.read_text()
    if NEW in text:
        print("already there")
        return 0
    if OLD not in text:
        print("FAIL  the anchor text is not in the document")
        return 1
    README.write_text(text.replace(OLD, NEW, 1))
    print("ok")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
