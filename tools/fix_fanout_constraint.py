#!/usr/bin/env python3
"""Correct MAX_FANOUT_CONSTRAINT to the PDK's own value.

Written as a script because the text is long and contains quotes that
an inline heredoc through a filter mangles.
"""
import pathlib

CONFIG = pathlib.Path(__file__).resolve().parent.parent / "src" / "config.json"

OLD_FANOUT = '"MAX_FANOUT_CONSTRAINT": 6,'
NEW_FANOUT = '"MAX_FANOUT_CONSTRAINT": 10,'

OLD_COMMENT = (
    '"//MAX_FANOUT_CONSTRAINT": "A REAL LIMIT, NOT ZERO. The PDK declares '
    'MAX_FANOUT_CONSTRAINT with pdk=True and ihp-sg13cmos5l/libs.tech/'
    'librelane/sg13cmos5l_stdcell/config.tcl:59 sets it to 10 -- with the '
    "PDK's own comment '# FIXME: A bit random ... from sky130'. The previous "
    'value of 0 was read as \'no limit\', but that is wrong: base.sdc calls '
    "'set_max_fanout $::env(MAX_FANOUT_CONSTRAINT) [current_design]' "
    'unconditionally, so 0 reaches the SDC as \'set_max_fanout 0.0000\' -- a '
    'limit nothing can meet. The DRC checker then reports EVERY net as a '
    'violation: the CI build\'s metrics.json says '
    'design__max_fanout_violation__count = 53104, against the released '
    "design's 301. The docs claimed 301 for the current build; that was the "
    "release's number. A limit of 0 also leaves the resizer free to build "
    'very long nets, and the critical path that broke the CI job is a chain '
    'of 24 buffers and 12 gates through the program-counter cone, with the '
    "resizer's own max_length and load_slew repair buffers inside it. The "
    'released design held set_max_fanout 10 and had +5.042 ns of setup slack '
    'at the slow corner. 6 is the value the passing sibling chip uses (on '
    'sky130A, not on this PDK) and is tighter than the PDK\'s 10; it is a '
    'starting point to be MEASURED, not a proven value.",'
)

NEW_COMMENT = (
    '"//MAX_FANOUT_CONSTRAINT": "THE PDK\'S OWN VALUE: 10. Three things '
    'have to be true at once, and only one of them is about the limit '
    'itself. ONE: the limit must be REAL. The previous value of 0 was read '
    "as 'no limit', but that is wrong -- base.sdc calls 'set_max_fanout "
    "$::env(MAX_FANOUT_CONSTRAINT) [current_design]' unconditionally, so 0 "
    "reaches the SDC as 'set_max_fanout 0.0000', a limit nothing can meet. "
    'The DRC checker then reports EVERY net as a violation: the CI build\'s '
    'metrics.json says design__max_fanout_violation__count = 53104, against '
    "the released design's 301. TWO: the limit must not be TIGHTER THAN THE "
    'PDK\'S OWN, because a tighter limit changes the shape of the fanout '
    'and clock trees, and the shape is what the router sees. Measured on '
    'this design: at 6, Metal3 came out at 98.98% of capacity with 16,660 '
    'congestion units and the global router reported \'finished with '
    "congestion', and the detailed router did not finish. The same "
    'documented experiment at 10 gave Metal3 94.47% with 10,601 congestion '
    'units. See docs/CONGESTION.md -- the buffer count barely changed '
    '(9,027 with the constraints, 9,017 without), so the constraints were '
    'not the cause of the congestion directly; they changed WHERE the '
    'demand landed. THREE: the limit must not be ABSENT, because a limit '
    'of 0 leaves the resizer free to build the very long nets that broke '
    'the CI job -- the critical path there was a chain of 24 buffers and 12 '
    "gates through the program-counter cone, with the resizer's own "
    'max_length and load_slew repair buffers inside it. So: the PDK\'s own '
    '10, which the released design held and which had +5.042 ns of setup '
    'slack at the slow corner. The 301 max-fanout violations it carried '
    'are a signoff item to waive or to fix in the design -- a paper item -- '
    'and the trade is deliberate: a jam in the router is a jam, and a '
    'violation is a paper item.",'
)


def main() -> int:
    text = CONFIG.read_text()

    if OLD_COMMENT not in text:
        print("FAIL  the MAX_FANOUT_CONSTRAINT comment is not the expected one")
        return 1
    if OLD_FANOUT not in text:
        print("FAIL  MAX_FANOUT_CONSTRAINT is not 6")
        return 1

    text = text.replace(OLD_COMMENT, NEW_COMMENT, 1)
    text = text.replace(OLD_FANOUT, NEW_FANOUT, 1)
    CONFIG.write_text(text)

    # It has to be valid JSON.
    import json
    json.loads(text)
    print("ok  MAX_FANOUT_CONSTRAINT is now the PDK's own 10")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
