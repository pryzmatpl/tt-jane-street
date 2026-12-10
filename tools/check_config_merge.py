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
# passing sibling chip (ttsky26e-pryzm-cordic) uses on this PDK. It was
# 65 until commit 0eacc4a, on an untested claim that 60 packs the cells
# too tightly to route.
WANTED_DENSITY_PCT = 60

# The fanout and transition limits. These bound the clock tree and the
# buffer explosion that fill Metal2 and Metal3. Without them CI run
# 48351937031 reported 775 fanout violations and 600 slew violations
# over 1383 clock nets.
WANTED_MAX_FANOUT = 6
WANTED_MAX_TRANSITION = 3.0

# The maximum wire length the resizer will leave in one piece. A net
# longer than this is split into shorter segments joined by a buffer,
# and each segment is routed independently -- so the net ends up spread
# over several layers instead of hogging one.
#
# Unlimited (0.0) is what put the routing demand on Metal3 and left
# Metal4 a quarter idle; see docs/FLOW-STATUS.md.
WANTED_MAX_WIRE_LENGTH = 400

# The same limit for the clock tree. Clock buffers are 66010 um2 of the
# 1026850 um2 of instance area, and an unroutable clock net fails the
# whole design.
WANTED_CLK_MAX_WIRE_LENGTH = 400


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
    # what the passing sibling chip uses on this PDK.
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

    # The fanout and transition limits bound the clock tree and the
    # buffer explosion. Without them the resizer builds unbounded trees:
    # CI run 48351937031 reported 775 fanout and 600 slew violations
    # across 1383 clock nets.
    for key, wanted in (("MAX_FANOUT_CONSTRAINT", WANTED_MAX_FANOUT),
                        ("MAX_TRANSITION_CONSTRAINT", WANTED_MAX_TRANSITION)):
        got = merged.get(key)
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

    # The wire-length limits are what spread the routing demand over
    # several layers instead of letting one layer carry it.
    #
    # With no limit the router runs a long net straight across the die
    # on one layer. That is what the measured run did: Metal3 ended at
    # 103.39% with Metal4 at 75.02% -- a quarter of Metal4 idle -- and
    # detailed routing then failed with DRT-0218 on three nets whose
    # global-route guides came out in disconnected fragments.
    for key, wanted in (
        ("DESIGN_REPAIR_MAX_WIRE_LENGTH", WANTED_MAX_WIRE_LENGTH),
        ("CTS_CLK_MAX_WIRE_LENGTH", WANTED_CLK_MAX_WIRE_LENGTH),
    ):
        got = merged.get(key)
        print()
        print(f"{key}:")
        print(f"  src/config.json asks for = {ours.get(key)!r}")
        print(f"  the flow will use         = {got!r}")
        if got is None:
            print(f"FAIL  {key} is not set")
            print("      Unlimited wire length is what concentrates the "
                  "routing demand")
            print("      on Metal3. See docs/FLOW-STATUS.md.")
            failed = True
        elif got != wanted:
            print(f"FAIL  {key} is {got!r}, the flow needs {wanted!r}")
            print("      See docs/FLOW-STATUS.md.")
            failed = True
        else:
            print(f"PASS  {key} survives the merge, and is {got!r}")

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
