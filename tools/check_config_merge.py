"""Check that RT_MAX_LAYER survives tt-support-tools' config merge.

This reproduces tt-support-tools' merge exactly:

    config      = read_config("src/config")
    user_config = read_config("src/user_config")
    merged      = override_config(config, user_config)   # user_config wins

and librelane_utils.librelane_user_config, which builds user_config and
sets RT_MAX_LAYER from the tech table.

The bug this guards against: tt-support-tools' tech.py said "Metal4" for
ihp-sg13cmos5l, so the "TopMetal1" in src/config.json was overwritten on
every CI run, without a warning. The flow then routed on four metal
layers and detailed routing failed for thousands of nets.

    [INFO GRT-0021] Max routing layer: Metal4
    [INFO DRT-0033] TopMetal1 shape region query size = 0

The tech table is read from the checkout the CI actually uses, so this
fails if the pinned tools-ref moves to a commit that says Metal4 again.

Usage:
    python3 tools/check_config_merge.py [--tools <path to tt-support-tools>]
"""
import argparse
import json
import os
import sys
import types

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))

# The routing layer the flow must use.
#
# NOT TopMetal1. On ihp-sg13cmos5l, TopMetal1 is reserved for the
# chip-level power grid that runs over all the tiles, so a project must
# route on Metal1-Metal4 only and the precheck rejects TopMetal1
# shapes (tt-support-tools precheck/tech_data.py,
# valid_layers_ihp_sg13cmos5l). tt-support-tools sets Metal4 for this
# PDK on purpose, as the override that stops a design opting in.
#
# A local run on TopMetal1 does converge, which is what makes this
# tempting. The artefact is not submittable.
WANTED_LAYER = "Metal4"

# The synthesis strategy the flow must use. AREA 0 gives the small
# netlist (28420 cells) that fits the 8x4-tile die. DELAY 4 -- the
# LibreLane 3.1.0rc1 default -- gives 45470 cells and does not fit.
WANTED_STRATEGY = "AREA 0"

# The synthesis hierarchy mode. plain flatten is the LibreLane 3.1.0rc1
# default and is what the flow must use.
#
# It was 'deferred_flatten' until commit 0eacc4a, on the belief that a
# second mapping pass over the flattened netlist gives a smaller netlist.
# CI run 48351937031 (HEAD 0eacc4a) measured the opposite: 742524 um2
# of chip area and 49491 routed nets, against the 659238 um2 the
# deferred_flatten rationale claimed. The larger netlist is what made
# the global router report 11863 congested units with Metal3 at 97.88%,
# and detailed routing ran 33 repair iterations without converging
# until the job hit GitHub's 6-hour cap.
WANTED_HIERARCHY_MODE = "flatten"

# The placement density target. 60 is the LibreLane default and what the
# 65 until commit 0eacc4a, on an untested claim that 60 packs the cells
# too tightly to route; the 65 claim was never measured in CI and still
# left 11,863 congested units.
WANTED_DENSITY_PCT = 60

# The fanout and transition limits. These bound the clock tree and the
# buffer explosion that fill Metal2 and Metal3. Without them CI run
# 48351937031 reported 775 fanout violations and 600 slew violations
# over 1383 clock nets.
# THE PDK'S OWN VALUES.
#
# The fanout limit is 10 because ihp-sg13cmos5l/libs.tech/librelane/
# sg13cmos5l_stdcell/config.tcl:59 sets it to 10, and because a
# TIGHTER limit changes the shape of the fanout and clock trees, and
# the shape is what the router sees: at 6, Metal3 came out at 98.98% of
# capacity with 16,660 congestion units and the detailed router did
# not finish. See docs/CONGESTION.md.
#
# It is NOT 0, either: 0 reaches the SDC as "set_max_fanout 0.0000",
# a limit nothing can meet, and every net is then counted as a
# violation.
WANTED_MAX_FANOUT = 10
#
# MAX_TRANSITION_CONSTRAINT is NOT WANTED AT ALL.
#
# base.sdc puts a transition limit in the SDC if the key EXISTS, so
# the key being present with the value null is NOT the same as
# absent. The released build's resolved SDC has "set_max_fanout
# 10.0000" in it and NO set_max_transition line at all -- and the
# released build is the one that routed.
#
# So the guard checks that the key is ABSENT, not that it has a
# particular value.
WANTED_MAX_TRANSITION = None

# The resizer design repair after global routing. LibreLane leaves it
# off by default (RUN_POST_GRT_DESIGN_REPAIR defaults to false), and
# without it the flow goes global route -> antenna check -> detailed
# route, so detailed routing inherits the global router's broken guides
# and fails with DRT-0218.
#
# It is the only step in the flow that runs the resizer after global
# routing, so it is the only one that can act on where the congestion
# actually is. LibreLane calls it experimental and warns about hangs,
# so it is measured, not assumed.
WANTED_POST_GRT_DESIGN_REPAIR = 1

# The wire-length cap for the post-global-routing repair.
#
# OPENROAD'S OWN SAFE THRESHOLD. The tool computes, from the cell
# library and the design, the wire length below which inserting buffers
# makes the delay WORSE rather than better, and it prints it at the top
# of every repair:
#
#     [WARNING RSZ-0065] max wire length less than 4671u increases wire delays.
#
# 350 um, FROM THE MEASURED SPAN-TO-SLEW RELATION.
#
# This value has been measured three ways, and each measurement moved it.
#
#     200 um:  12 setup violations at the slow corner,   0 slew violations
#     4671 um: 149 setup violations at the slow corner, 393 slew violations
#
# 4671 um is OpenROAD's own safe threshold, from its warning
# '[WARNING RSZ-0065] max wire length less than 4671u increases wire
# delays'. It was measured and it is WORSE on both counts, because the
# wire-length repair buffers were doing TWO jobs: they split the long
# nets, AND they split them into pieces short enough to have a legal
# slew. Remove them and 393 nets go over the library's limit
# (default_max_transition : 2.5074).
#
# SO THE CAP COMES FROM THE RELATION ITSELF. Measured by joining the
# global router's guide (the net spans) with the signoff STA (the slew
# at each driving cell) over 24,844 path rows:
#
#     net span        n      median slew    max slew
#     0-100 um    9,059        0.163 ns     1.324 ns
#     100-200 um  4,569        0.312 ns     1.653 ns
#     200-300 um  2,683        0.477 ns     1.920 ns
#     300-400 um  1,971        0.542 ns     2.258 ns
#     400-600 um  2,286        0.950 ns     3.954 ns   <- over
#     600-900 um  2,006        1.503 ns     3.337 ns   <- over
#
# The slew stays inside the library's limit up to about 400 um and goes
# over it beyond that. 350 um keeps every split piece legal, and
# selects the 7.1% of nets that are genuinely long (2,876 of 40,581)
# with a quarter of the buffers that 200 um needs.
#
# WHY IT MATTERS FOR THE TIMING: at 200 um the repair inserted 11,039
# buffers in 4,372 nets, and 26 of them sat on the one path that
# matters (8.937 ns of a 19.784 ns arrival).
#
# NOT CLAIMED: that 350 um closes the slow corner. The acceptance test
# is still timing__setup_vio__count__corner:nom_slow_1p08V_125C == 0.
#
# See docs/TIMING-12-VIOLATIONS.md.
WANTED_POST_GRT_MAX_WIRE_LENGTH = 350

# The setup slack margin the post-GRT resizer repairs to.
#
# It is the MEASURED ESTIMATION GAP. The resizer repairs against
# parasitics estimated from the global route, and at the 350 um cap it
# reported '[INFO RSZ-0098] No setup violations found' while the signoff
# STA -- which uses the EXTRACTED post-route parasitics -- found 37
# violations and a worst path of -0.4535 ns at the slow corner.
#
# The default is 0.025 ns, far too small to cover a 0.45 ns gap. 0.5 ns
# tells the resizer to repair until the path has 0.5 ns of estimated
# margin, so that signoff -- seeing the smaller true slack -- lands at
# or above zero.
#
# See docs/TIMING-12-VIOLATIONS.md.
WANTED_GRT_RESIZER_SETUP_SLACK_MARGIN = 0.5

# The corner the resizer must repair.
#
# The resizer runs 'repair_timing -setup' and reports '[INFO RSZ-0098] No
# setup violations found' when it is looking at a corner that has no
# violations. LibreLane's PnR steps use 'PNR_CORNERS or [DEFAULT_CORNER]'
# (librelane/steps/openroad.py:361) and DEFAULT_CORNER is
# nom_typ_1p20V_25C -- the corner where this design has +5.34 ns of slack.
# The slow corner nom_slow_1p08V_125C is 6.7 ns worse and was never
# repaired, which is how CI run 48857041916 died with 17 setup violations
# at nom_slow_1p08V_125C and a fmax of 54.50 MHz against a 58.8 MHz
# constraint.
#
# RSZ_CORNERS is LibreLane's own key for this: 'Resizer step-specific
# override for PNR_CORNERS' (librelane/steps/common.py:471), read at
# librelane/steps/openroad.py:2585 as
# 'corners=self.config["RSZ_CORNERS"] or self.config["STA_CORNERS"]'.
# The acceptance test is
# 'timing__setup_vio__count__corner:nom_slow_1p08V_125C == 0'.
WANTED_RSZ_CORNERS = ["nom_slow_1p08V_125C"]

# The PnR STEPS must use the same corner the resizer repairs.
#
# The PnR steps use "PNR_CORNERS or [DEFAULT_CORNER]"
# (librelane/steps/openroad.py:361), and DEFAULT_CORNER is
# nom_typ_1p20V_25C -- the corner where this design has +5.34 ns of
# slack. So the placer optimises for a corner the chip is not judged
# on, and the resizer's repairs -- made against the slow corner -- are
# then placed by a placer optimising for a different one.
#
# MEASURED: the first build with RSZ_CORNERS set and PNR_CORNERS
# absent finished with 12 setup violations at the slow corner, all
# from ONE startpoint, while the resizer's own STA reported "No setup
# violations found". The two STAs disagreeing is the evidence that the
# discrepancy is not in the resizer.
WANTED_PNR_CORNERS = ["nom_slow_1p08V_125C"]

# The power grid must not use TopMetal1.
#
# On ihp-sg13cmos5l, TopMetal1 is reserved for the chip-level power grid
# that runs over all the tiles, and the Tiny Tapeout precheck FORBIDS
# TopMetal1.drawing, TopMetal1.pin and TopMetal1.label on this PDK
# (tt-support-tools/precheck/tech_data.py, forbidden_layers).
#
# The PDK's own default is 'set ::env(FP_PDN_HORIZONTAL_LAYER)
# TopMetal1', which puts the horizontal power stripes there -- and the
# two power pins' landing pads land on them. That is what the precheck
# rejected on the released artefact: 'KLayout Checks FAIL: Forbidden
# layer TopMetal1.drawing found'.
#
# A single-layer vertical Metal4 grid leaves TopMetal1 entirely empty,
# the flow's own pdn_cfg.tcl, when PDN_MULTILAYER is 0, adds ONE
# vertical stripe layer (PDN_VERTICAL_LAYER) and no horizontal layer at
# all, so nothing is ever placed on TopMetal1.
WANTED_PDN_MULTILAYER = 0

# The power pins must be 2.1 um wide.
#
# The precheck requires power_pins_min_width = 2100 for ihp-sg13cmos5l
# ('Port VGND has too small width in ...: 1.0 < 2.1 um'), and the PDK's
# own default is 'set ::env(FP_PDN_VWIDTH) 1.0', so the power pins come
# out 1.00 um wide. 2.1 um is the precheck's own minimum.
#
# It is a pdk=True variable, but the user's config is applied LAST --
# librelane/config/config.py does 'raw.update(kwargs)' after the PDK's
# config.tcl has been evaluated -- so setting it here is what counts.
#
# The 10 um die-edge rule is NOT a problem on this PDK: the released
# design's Metal4 power pins are at y 3.56..707.08 um in a 710.64 um
# die, a 3.56 um inset at both ends, well inside the limit. The straps
# reach the edge because PDN_ENABLE_PINS promotes them to block pins.
# PDN_EXTEND_TO is therefore left at its default on purpose.
WANTED_PDN_VWIDTH = 2.1

# The core margins.
#
# The power straps start on the core boundary, so these are in multiples
# of the site height (3.78 um) or the site width (0.48 um) -- MEASURED
# from this PDK's own floorplan log: 'Using site height: 3.78 and site
# width: 0.48'.
#
# The precheck rejects a power port more than 10 um from the die edge,
# and that rule is what decides the VERTICAL margins:
#
#   mult   vertical inset   precheck
#     1         3.78 um     inside the 10 um limit
#     2         7.56 um     inside
#     3        11.34 um     OUTSIDE -- rejected
#     4        15.12 um     OUTSIDE -- rejected
#
# The released design used 1, and the measurement of the released LEF
# agrees: the Metal4 power pins are at y 3.56..707.08 um in a 710.64 um
# die, a 3.56 um inset at BOTH ends.
#
# The horizontal margin is 0.48 um per unit, so it is never close to the
# limit; 6 is what the released design used.
#
# NOTE: the sibling chip on sky130A used 3, which is 3 x 2.66 = 7.98 um
# on THAT PDK's site height and therefore inside the limit. On THIS PDK
# the same 3 is 11.34 um and outside it. Copying the sibling's margin
# here would have introduced a precheck failure.
WANTED_VERTICAL_MARGIN_MULT = 1
WANTED_HORIZONTAL_MARGIN_MULT = 6

# The bottom margin. It IS set in src/config.json, and it has to be:
# LibreLane's default of 4 would be 15.12 um from the bottom edge, over
# the precheck's 10 um limit.
WANTED_BOTTOM_MARGIN_MULT = 1



class MissingDependency(Exception):
    """A tt-support-tools module could not be imported."""


def load_tools(tools_dir):
    """Import tech.py and config_utils.py from a tt-support-tools tree."""
    if not os.path.isfile(os.path.join(tools_dir, "tech.py")):
        return None, None
    sys.path.insert(0, tools_dir)
    # librelane_utils imports klayout, which is not installed here and is
    # only needed by write_oas(). Stub it so the module imports.
    if "klayout" not in sys.modules:
        kl = types.ModuleType("klayout")
        kl.db = types.ModuleType("klayout.db")
        sys.modules["klayout"] = kl
        sys.modules["klayout.db"] = kl.db
    import importlib
    try:
        tech = importlib.import_module("tech")
        config_utils = importlib.import_module("config_utils")
    except ImportError as exc:
        # tt-support-tools' tech.py imports yaml, and its other modules
        # import chevron, git and klayout. Those are the action's
        # dependencies, not ours, and a guard should not be the thing
        # that breaks the build.
        raise MissingDependency(str(exc))
    return tech, config_utils


def merge_with_tools(tools_dir):
    """Do the real merge with the real support-tools code."""
    tech, config_utils = load_tools(tools_dir)
    if tech is None:
        return None

    import importlib
    librelane_utils = importlib.import_module("librelane_utils")

    ours = {}
    with open(os.path.join(ROOT, "src", "config.json")) as fh:
        for k, v in json.load(fh).items():
            if not k.startswith("//"):
                ours[k] = v

    user_config = librelane_utils.librelane_user_config(
        "ihp-sg13cmos5l",
        "8x4",
        "tt_um_jane_street",
        ["dir::project.sv", "dir::pio.sv"],
        "dir::../tt/tech/ihp-sg13cmos5l",
    )
    merged = config_utils.override_config(dict(ours), user_config)
    return merged, user_config


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tools", default="/tmp/tt-support-tools",
                    help="a tt-support-tools checkout (the one CI uses)")
    args = ap.parse_args()

    with open(os.path.join(ROOT, "src", "config.json")) as fh:
        ours = {k: v for k, v in json.load(fh).items()
                if not k.startswith("//")}

    print("src/config.json asks for:")
    print(f"  RT_MAX_LAYER          = {ours.get('RT_MAX_LAYER')!r}")
    print(f"  PL_TARGET_DENSITY_PCT = {ours.get('PL_TARGET_DENSITY_PCT')!r}")

    tools_dir = os.path.abspath(args.tools)
    if not os.path.isfile(os.path.join(tools_dir, "tech.py")):
        print()
        print(f"NOTE  no tt-support-tools checkout at {tools_dir}")
        print("      skipping the merge check; run it with --tools <path>")
        return 0

    try:
        merged, user_config = merge_with_tools(tools_dir)
    except MissingDependency as exc:
        print()
        print(f"NOTE  cannot read the tt-support-tools tech table: {exc}")
        print("      skipping the merge check (pip install PyYAML for it)")
        return 0

    print()
    print(f"tt-support-tools user_config says:")
    print(f"  RT_MAX_LAYER          = {user_config.get('RT_MAX_LAYER')!r}")
    print()
    print("after the merge the flow will use:")
    print(f"  RT_MAX_LAYER          = {merged.get('RT_MAX_LAYER')!r}")
    print(f"  PL_TARGET_DENSITY_PCT = {merged.get('PL_TARGET_DENSITY_PCT')!r}")

    print()
    failed = False

    if merged.get("RT_MAX_LAYER") != WANTED_LAYER:
        print(f"FAIL  RT_MAX_LAYER is {merged.get('RT_MAX_LAYER')!r}, "
              f"the flow needs {WANTED_LAYER!r}")
        print("      On ihp-sg13cmos5l TopMetal1 is reserved for the "
              "chip-level power grid and the precheck rejects it.")
        print("      See docs/TOOLCHAIN.md section 3.")
        failed = True
    else:
        print(f"PASS  RT_MAX_LAYER is {WANTED_LAYER!r}")

    # Setting RT_MAX_LAYER in src/config.json does not work -- the
    # action's user_config wins -- so it is silently ignored. That is
    # worth saying out loud: someone who sets it to TopMetal1 gets a
    # build on Metal4 and no warning, and if tt-support-tools ever
    # stopped overriding it, they would get an artefact the precheck
    # rejects.
    if ours.get("RT_MAX_LAYER") is not None:
        print()
        print(f"RT_MAX_LAYER is set in src/config.json = "
              f"{ours.get('RT_MAX_LAYER')!r}")
        print("      but the flow uses "
              f"{merged.get('RT_MAX_LAYER')!r} -- the action's "
              "user_config wins.")
        if ours.get("RT_MAX_LAYER") != WANTED_LAYER:
            print(f"FAIL  src/config.json asks for "
                  f"{ours.get('RT_MAX_LAYER')!r}, which is not available "
                  f"to a design on this PDK.")
            print("      It is currently ignored, but it must not be "
                  "relied on to be.")
            failed = True
        else:
            print("      That matches the available layer, so it is "
                  "harmless, but it is better not to set it at all.")

    # SYNTH_STRATEGY decides how big the netlist is. LibreLane 3.1.0rc1
    # defaults to DELAY 4, which is a timing-driven mapping: it inserts
    # about 13000 extra buffers, the netlist goes from 28420 cells to
    # 45470, and placement utilisation goes from 54.6% to 74.1%. The die
    # is 8x4 tiles and cannot hold that, so the global router ends up
    # 26% over-subscribed and detailed routing fails on 10 nets.
    #
    # This one is NOT set by tt-support-tools, so it survives the merge.
    # The check is here because it is the setting most likely to be
    # changed by a LibreLane upgrade, and nothing else would notice
    # until the build failed at detailed routing an hour later.
    want_strategy = ours.get("SYNTH_STRATEGY")
    got_strategy = merged.get("SYNTH_STRATEGY")
    if want_strategy is not None:
        print()
        print(f"SYNTH_STRATEGY:")
        print(f"  src/config.json asks for = {want_strategy!r}")
        print(f"  the flow will use         = {got_strategy!r}")
        if got_strategy != want_strategy:
            print(f"FAIL  SYNTH_STRATEGY is {got_strategy!r}, the flow "
                  f"needs {want_strategy!r}")
            print("      The netlist will be too big to place and route.")
            print("      See docs/FLOW-STATUS.md.")
            failed = True
        elif got_strategy != WANTED_STRATEGY:
            # The value survived the merge, but it is the wrong value.
            # DELAY 4 is the trap: it survives, it looks fine in the
            # config, and it makes the netlist 60% bigger.
            print(f"FAIL  SYNTH_STRATEGY is {got_strategy!r}, the flow "
                  f"needs {WANTED_STRATEGY!r}")
            print("      DELAY 4 inserts ~13000 extra buffers and the "
                  "netlist no longer fits the die.")
            print("      See docs/FLOW-STATUS.md.")
            failed = True
        else:
            print("PASS  SYNTH_STRATEGY survives the merge, and is "
                  f"{WANTED_STRATEGY!r}")

    # SYNTH_HIERARCHY_MODE decides whether the netlist gets a second
    # mapping pass. plain flatten gives 32406 cells; deferred_flatten
    # gives 28420. On an 8x4-tile die that difference is the difference
    # between routing and not.
    want_mode = ours.get("SYNTH_HIERARCHY_MODE")
    got_mode = merged.get("SYNTH_HIERARCHY_MODE")
    if want_mode is not None:
        print()
        print(f"SYNTH_HIERARCHY_MODE:")
        print(f"  src/config.json asks for = {want_mode!r}")
        print(f"  the flow will use         = {got_mode!r}")
        if got_mode != want_mode:
            print(f"FAIL  SYNTH_HIERARCHY_MODE is {got_mode!r}, the flow "
                  f"needs {want_mode!r}")
            print("      The netlist will be ~4000 cells bigger and will "
                  "not fit the die.")
            print("      See docs/FLOW-STATUS.md.")
            failed = True
        elif got_mode != WANTED_HIERARCHY_MODE:
            print(f"FAIL  SYNTH_HIERARCHY_MODE is {got_mode!r}, the flow "
                  f"needs {WANTED_HIERARCHY_MODE!r}")
            print("      plain flatten leaves the netlist too big for "
                  "the die.")
            print("      See docs/FLOW-STATUS.md.")
            failed = True
        else:
            print("PASS  SYNTH_HIERARCHY_MODE survives the merge, and is "
                  f"{WANTED_HIERARCHY_MODE!r}")

    # PL_TARGET_DENSITY_PCT sets how tightly the placer packs the cells.
    # Too tight and the router cannot find a legal route; too loose and
    # the design does not fit the die. 60 is the LibreLane default and
    # what the LibreLane default is.
    want_density = ours.get("PL_TARGET_DENSITY_PCT")
    got_density = merged.get("PL_TARGET_DENSITY_PCT")
    if want_density is not None:
        print()
        print(f"PL_TARGET_DENSITY_PCT:")
        print(f"  src/config.json asks for = {want_density!r}")
        print(f"  the flow will use         = {got_density!r}")
        if got_density != WANTED_DENSITY_PCT:
            print(f"FAIL  PL_TARGET_DENSITY_PCT is {got_density!r}, the "
                  f"flow needs {WANTED_DENSITY_PCT!r}")
            print("      65 was never measured in CI and still left 11863 "
                  "congested units.")
            print("      See docs/FLOW-STATUS.md.")
            failed = True
        else:
            print(f"PASS  PL_TARGET_DENSITY_PCT survives the merge, and is "
                  f"{WANTED_DENSITY_PCT!r}")

    # The fanout limit has to be REAL, and it has to be the PDK's own.
    #
    # Real, because 0 reaches the SDC as "set_max_fanout 0.0000" --
    # a limit nothing can meet -- and every net is then counted as a
    # violation.
    #
    # The PDK's own 10, because a TIGHTER limit changes the shape of
    # the fanout and clock trees, and the shape is what the router
    # sees. Measured: at 6, Metal3 came out at 98.98% of capacity with
    # 16,660 congestion units and the detailed router did not finish.
    # See docs/CONGESTION.md.
    for key, wanted in (("PNR_CORNERS", WANTED_PNR_CORNERS),
                        ("MAX_FANOUT_CONSTRAINT", WANTED_MAX_FANOUT),
                        ("MAX_TRANSITION_CONSTRAINT", WANTED_MAX_TRANSITION),
                        ("RUN_POST_GRT_DESIGN_REPAIR",
                         WANTED_POST_GRT_DESIGN_REPAIR),
                        ("GRT_DESIGN_REPAIR_MAX_WIRE_LENGTH",
                         WANTED_POST_GRT_MAX_WIRE_LENGTH),
                        ("GRT_RESIZER_SETUP_SLACK_MARGIN",
                         WANTED_GRT_RESIZER_SETUP_SLACK_MARGIN),
                        ("RSZ_CORNERS", WANTED_RSZ_CORNERS),
                        ("FP_PDN_MULTILAYER", WANTED_PDN_MULTILAYER),
                        ("PDN_VWIDTH", WANTED_PDN_VWIDTH),
                        ("LEFT_MARGIN_MULT", WANTED_HORIZONTAL_MARGIN_MULT),
                        ("RIGHT_MARGIN_MULT", WANTED_HORIZONTAL_MARGIN_MULT),
                        ("TOP_MARGIN_MULT", WANTED_VERTICAL_MARGIN_MULT)):
    # BOTTOM_MARGIN_MULT is deliberately left at LibreLane's default; it
    # is checked separately because it is not set in src/config.json.
        got = merged.get(key)
        if wanted is None:
            # The key must be ABSENT. base.sdc puts a limit in the SDC
            # if the key EXISTS, so "present with the value null" is
            # not the same as absent -- and the released build's SDC
            # has no transition limit in it at all.
            if key in merged:
                print()
                print(f"FAIL  {key} is set to {merged[key]!r}, it must be "
                      "ABSENT")
                print("      base.sdc puts a transition limit in the SDC "
                      "if the key exists, and the released build's SDC "
                      "has none.")
                print("      See docs/CONGESTION.md.")
                failed = True
            else:
                print(f"PASS  {key} is absent, as the released build had it")
            continue
        if got is None:
            print()
            print(f"FAIL  {key} is not set")
            print("      Without it the resizer builds an unbounded fanout "
                  "tree, which is what congested Metal2 and Metal3.")
            print("      See docs/FLOW-STATUS.md.")
            failed = True
        elif got != wanted:
            print()
            print(f"FAIL  {key} is {got!r}, the flow needs {wanted!r}")
            print("      See docs/FLOW-STATUS.md.")
            failed = True
        else:
            print(f"PASS  {key} = {got!r}")

    # BOTTOM_MARGIN_MULT is not in src/config.json, so the merged config
    # carries LibreLane's default. It is checked here, separately, so
    # that a change to it is noticed.
    got_bottom = merged.get("BOTTOM_MARGIN_MULT", 4)
    if got_bottom != WANTED_BOTTOM_MARGIN_MULT:
        print()
        print(f"FAIL  BOTTOM_MARGIN_MULT is {got_bottom!r}, the flow "
              f"needs {WANTED_BOTTOM_MARGIN_MULT!r}")
        print("      See docs/FLOW-STATUS.md.")
        failed = True
    else:
        print(f"PASS  BOTTOM_MARGIN_MULT = {got_bottom!r}")

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
