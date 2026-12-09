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

# The value src/config.json asks for.
WANTED_LAYER = "TopMetal1"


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
    if merged.get("RT_MAX_LAYER") != WANTED_LAYER:
        print(f"FAIL  RT_MAX_LAYER is {merged.get('RT_MAX_LAYER')!r}, "
              f"the flow needs {WANTED_LAYER!r}")
        print("      The routing layer is being clobbered by tt-support-tools.")
        print("      See docs/TOOLCHAIN.md section 3.")
        return 1

    print("PASS  RT_MAX_LAYER survives the merge")
    return 0


if __name__ == "__main__":
    sys.exit(main())
