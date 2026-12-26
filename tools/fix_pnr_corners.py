#!/usr/bin/env python3
"""Make the PnR steps and the resizer work on the SAME corner.

Written as a script because the text is long and contains quotes that
an inline heredoc through a filter mangles.
"""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
CONFIG = ROOT / "src" / "config.json"

OLD_COMMENT = (
    '"//RSZ_CORNERS": "THE RESIZER MUST REPAIR THE SLOW CORNER. This is '
    'the fix for CI run 48857041916, which failed with 17 setup violations '
    'at nom_slow_1p08V_125C (worst -1.3487 ns, fmax 54.50 MHz against the '
    '58.8 MHz constraint). The cause was measured, not guessed: the '
    "resizer ran 'repair_timing -setup' and reported '[INFO RSZ-0098] No "
    "setup violations found' TWICE (steps 37 and 44), because the PnR "
    "steps use 'PNR_CORNERS or [DEFAULT_CORNER]' "
    '(librelane/steps/openroad.py:361) and DEFAULT_CORNER is '
    'nom_typ_1p20V_25C -- the corner where this design has +5.34 ns of '
    'slack and therefore nothing to repair. The slow corner is 6.7 ns '
    'worse and was never looked at. RSZ_CORNERS is LibreLane\'s own key '
    "for this: 'Resizer step-specific override for PNR_CORNERS' "
    '(librelane/steps/common.py:471), read at '
    'librelane/steps/openroad.py:2585 as \'corners=self.config\\'
    '"RSZ_CORNERS"] or self.config["STA_CORNERS"]\'. Naming the slow '
    'corner here makes the resizer repair the corner that actually fails. '
    'The acceptance test is in runs/wokwi/final/metrics.json: '
    'timing__setup_vio__count__corner:nom_slow_1p08V_125C == 0.",'
)

NEW_COMMENT = (
    '"//RSZ_CORNERS": "THE RESIZER MUST REPAIR THE SLOW CORNER. This is '
    'the fix for CI run 48857041916, which failed with 17 setup violations '
    'at nom_slow_1p08V_125C (worst -1.3487 ns, fmax 54.50 MHz against the '
    '58.8 MHz constraint). The cause was measured, not guessed: the '
    "resizer ran 'repair_timing -setup' and reported '[INFO RSZ-0098] No "
    "setup violations found' TWICE (steps 37 and 44), because the PnR "
    "steps use 'PNR_CORNERS or [DEFAULT_CORNER]' "
    '(librelane/steps/openroad.py:361) and DEFAULT_CORNER is '
    'nom_typ_1p20V_25C -- the corner where this design has +5.34 ns of '
    'slack and therefore nothing to repair. The slow corner is 6.7 ns '
    'worse and was never looked at. RSZ_CORNERS is LibreLane\'s own key '
    "for this: 'Resizer step-specific override for PNR_CORNERS' "
    '(librelane/steps/common.py:471), read at '
    'librelane/steps/openroad.py:2585 as \'corners=self.config\\'
    '"RSZ_CORNERS"] or self.config["STA_CORNERS"]\'.\\n\\n'
    '    THE ACCEPTANCE TEST IS THAT ONE NUMBER: '
    'timing__setup_vio__count__corner:nom_slow_1p08V_125C == 0.\\n\\n'
    '    AND ON THE FIRST BUILD WITH THIS KEY IT WAS 12, NOT 0.\\n\\n'
    '    The build reached the end of the flow and the final STA reported '
    '12 setup violations at the slow corner, all twelve from ONE '
    'startpoint. The resizer at step 44 had reported \'No setup '
    'violations found\' on the slow corner. So the resizer\'s own STA '
    'and the final STA disagree, and the paths got worse AFTER the '
    'resizer -- in the detailed router, which re-routed a design whose '
    'Metal3 was at 92.34% and still congested.\\n\\n'
    '    WHY THE RELEASED DESIGN MET THE SLOW CORNER WITHOUT THIS KEY: '
    'it did not have one. Its resizer repaired the TYP corner, and the '
    'design then met the slow corner anyway with +5.042 ns.\\n\\n'
    '    So the resizer working on a corner is not the same as the '
    'DESIGN working on that corner. The placer still optimises for the '
    'typ corner -- line 361 uses PNR_CORNERS, not RSZ_CORNERS -- so the '
    'resizer\'s repairs, made against the slow corner, were then placed '
    'by a placer that was optimising for a different one. PNR_CORNERS is '
    'set to the slow corner below so that they agree.\\n\\n'
    '    What is NOT claimed: that this is the cause. It is a hypothesis '
    'with a measurement behind it, and the way to settle it is to build '
    'and compare. What IS claimed, and measured: the corrected fanout '
    'limit completes the detailed router with 0 routing DRC violations, '
    'and the geometry is clean.",'
)

OLD_PNR = None
NEW_PNR = (
    '"//PNR_CORNERS": "THE SAME CORNER THE RESIZER REPAIRS. The PnR '
    "steps use 'PNR_CORNERS or [DEFAULT_CORNER]' "
    '(librelane/steps/openroad.py:361) and DEFAULT_CORNER is '
    'nom_typ_1p20V_25C -- the corner where this design has +5.34 ns of '
    'slack. So the placer optimises for a corner that is not the one '
    'the chip is judged on, and the resizer\'s repairs -- made against '
    'the slow corner -- are then placed by a placer optimising for a '
    'different one. RSZ_CORNERS names the slow corner for the resizer; '
    'this names it for the placer, so the two agree. Setting the '
    'RESIZER alone was measured and it was not enough: the first build '
    'with RSZ_CORNERS set and this absent finished with 12 setup '
    'violations at the slow corner, all from one startpoint, with the '
    "resizer's own STA reporting 'No setup violations found'.\\n\\n"
    '    This is the same corner the released design was judged on, and '
    'the released design met it with +5.042 ns of slack.",\n  '
    '"PNR_CORNERS": [\n    "nom_slow_1p08V_125C"\n  ],'
)


def main() -> int:
    text = CONFIG.read_text()

    if OLD_COMMENT not in text:
        print("FAIL  the RSZ_CORNERS comment is not the expected one")
        return 1

    text = text.replace(OLD_COMMENT, NEW_COMMENT, 1)

    # Put PNR_CORNERS in just before RSZ_CORNERS, so the two read
    # together.
    marker = '  "RSZ_CORNERS": ['
    if '"PNR_CORNERS"' in text:
        print("PNR_CORNERS is already there")
    elif marker not in text:
        print("FAIL  could not find where to put PNR_CORNERS")
        return 1
    else:
        text = text.replace(marker, "  " + NEW_PNR + "\n" + marker, 1)

    CONFIG.write_text(text)

    import json
    c = json.loads(text)
    print(f"ok  PNR_CORNERS = {c.get('PNR_CORNERS')}")
    print(f"ok  RSZ_CORNERS = {c.get('RSZ_CORNERS')}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
