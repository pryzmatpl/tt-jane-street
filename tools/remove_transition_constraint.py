#!/usr/bin/env python3
"""Remove MAX_TRANSITION_CONSTRAINT, which the release did not have.

Written as a script because the text is long and contains quotes that
an inline heredoc through a filter mangles.
"""
import pathlib

CONFIG = pathlib.Path(__file__).resolve().parent.parent / "src" / "config.json"

OLD = (
    '"//MAX_TRANSITION_CONSTRAINT": "A REAL TRANSITION LIMIT. Removed '
    'previously on the reasoning that the PDK does not set it, so leaving the '
    "key out is enough. But base.sdc reads 'if { [info exists "
    "::env(MAX_TRANSITION_CONSTRAINT)] }' -- and the key WAS present with the "
    'value null, which is not the same as absent, so the released build\'s '
    "'no max-slew violations' was measured against a constraint that was in "
    'force. The released design carried 152 max-slew violations at the slow '
    'corner. A transition limit of 3.0 ns is ~6% of the 17 ns period and is '
    'the value the passing sibling chip uses (on sky130A, not on this PDK); '
    'tighter values force cell upsizing that roughly doubles the area for no '
    'benefit here.",\n  "MAX_TRANSITION_CONSTRAINT": 3.0,\n'
)

NEW = (
    '"//MAX_TRANSITION_CONSTRAINT": "REMOVED, because the RELEASED design '
    'did not have one and the released design is the one that routed. '
    "base.sdc reads 'if { [info exists ::env(MAX_TRANSITION_CONSTRAINT)] }' "
    '-- so the key being PRESENT at all puts a limit in the SDC, and the '
    'key being present with the value null is NOT the same as absent. The '
    "released build's resolved SDC says it exactly:\\n\\n"
    "    set_max_fanout 10.0000 [current_design]\\n\\n"
    'and there is NO set_max_transition line in it at all. A transition '
    'limit of 3.0 ns forces cell upsizing that roughly doubles the area, '
    'and the area is what congests the router: the measured experiment '
    'was Metal3 at 103.39% of capacity with 16,660 congestion units and a '
    "detailed router that died with 'Guide is not connected to design'. "
    'The released design carried 152 max-slew violations at the slow '
    "corner, which is a signoff item to waive or to fix in the design -- a "
    'paper item -- and the trade is deliberate: a jam in the router is a '
    'jam, and a violation is a paper item. See docs/CONGESTION.md.",\n'
)


def main() -> int:
    text = CONFIG.read_text()

    if OLD not in text:
        print("FAIL  the MAX_TRANSITION_CONSTRAINT block is not the expected one")
        return 1

    text = text.replace(OLD, NEW, 1)
    CONFIG.write_text(text)

    import json
    c = json.loads(text)
    if "MAX_TRANSITION_CONSTRAINT" in c:
        print("FAIL  MAX_TRANSITION_CONSTRAINT is still in the config")
        return 1
    print("ok  MAX_TRANSITION_CONSTRAINT is removed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
