"""Check the power pins against the Tiny Tapeout precheck's own rules.

The precheck has three rules about the power pins that a design can
violate, and all three are geometry rules on the flow's OUTPUT, not on
the design:

  1. the power pins must be on the layer the precheck expects
     (power_pins_layer: "Metal4" for ihp-sg13cmos5l);
  2. they must be at least power_pins_min_width wide (2100 = 2.1 um);
  3. they must be within 10 um of the die edge, at the bottom and at the
     top.

Rule 3 is the one that is easy to get wrong, because the inset is a
MULTIPLE of the site height, and the site height is a property of the
PDK. A margin that is legal on one PDK is illegal on another:

    site height    mult 3     precheck's 10 um rule
    sky130A         2.66 um   7.98 um    inside
    ihp-sg13cmos5l  3.78 um  11.34 um    OUTSIDE

So this check computes the inset from the PDK's OWN site dimensions and
compares it against the precheck's limit. It does not compare a margin
against another design's margin.

The site dimensions are read from the PDK's LEF, which is where
OpenROAD reads them from too.

Usage:
    python3 tools/check_power_pins.py [--pdk-root <path>]
"""
import argparse
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

# The precheck's rule, from tt-support-tools/precheck/tech_data.py.
#
#     power_pins_layer = {"ihp-sg13cmos5l": "Metal4", ...}
#     power_pins_min_width = {"ihp-sg13cmos5l": 2100, ...}   # 2.1 um
#
# and from tt-support-tools/precheck/pin_check.py:
#
#     if not is_micro and by > 10000:
#         logging.error(f"Port {current_pin} is too far from bottom edge ...")
#     if not is_micro and template.die_height - ty > 10000:
#         logging.error(f"Port {current_pin} is too far from top edge ...")
#
# 10000 is in database units, and the DEF says UNITS DISTANCE MICRONS
# 1000, so 10000 units = 10 um.
POWER_PIN_LAYER = "Metal4"
POWER_PIN_MIN_WIDTH_UM = 2.1
POWER_PIN_MAX_INSET_UM = 10.0

# The core margins this design uses.
VERTICAL_MARGIN_MULT = 1
HORIZONTAL_MARGIN_MULT = 6


def read_site(pdk_root: str, pdk: str = "ihp-sg13cmos5l"):
    """The site height and width, from the PDK's LEF.

    OpenROAD reads the site from the LEF's SITE definition, and the
    floorplan step prints 'Using site height: X and site width: Y', so
    this is the same number the flow uses.
    """
    # The PDK root may or may not already contain the PDK's name -- the
    # CI's PDK_ROOT is the root that CONTAINS ihp-sg13cmos5l, while a
    # local cache is often the PDK directory itself. Try both, and try
    # the PDK directory under the root.
    roots = [pdk_root]
    if os.path.basename(pdk_root.rstrip("/")) != pdk:
        roots.append(os.path.join(pdk_root, pdk))

    # The standard-cell library is NOT named after the PDK: the PDK is
    # 'ihp-sg13cmos5l' and its stdcell library is 'sg13cmos5l_stdcell'.
    # Both spellings are tried.
    scl = pdk.split("-", 1)[-1] + "_stdcell"
    candidates = []
    for root in roots:
        for lib in (scl, pdk + "_stdcell"):
            for rel in (
                "libs.ref/%s/lef/%s.lef" % (lib, lib),
                "libs.tech/librelane/%s/lef/%s.lef" % (lib, lib),
                "libs.tech/openlane/%s/lef/%s.lef" % (lib, lib),
            ):
                candidates.append(os.path.join(root, rel))

    # The LEF's SITE block is:
    #
    #     SITE  CoreSite
    #         CLASS       CORE ;
    #         SYMMETRY    Y ;
    #         SIZE        0.48 BY 3.78 ;
    #
    # so the SIZE is WIDTH BY HEIGHT.
    # NOTE: in this LEF the SITE header has NO semicolon ('SITE  CoreSite')
    # and the block ends with 'END  CoreSite' -- also without one. Both
    # are unusual, and both have to be matched as they are.
    site_re = re.compile(
        r"^\s*SITE\s+(?P<name>\S+)\s*\n(?P<body>.*?)^\s*END\s+(?P=name)\b",
        re.S | re.M,
    )
    size_re = re.compile(r"SIZE\s+([\d.]+)\s+BY\s+([\d.]+)\s*;")
    for path in candidates:
        if not os.path.isfile(path):
            continue
        with open(path) as fh:
            text = fh.read()
        for block in site_re.finditer(text):
            m = size_re.search(block.group("body"))
            if m:
                width, height = float(m.group(1)), float(m.group(2))
                return height, width, path
    return None, None, None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pdk-root", default=os.environ.get("PDK_ROOT", ""))
    args = ap.parse_args()

    print("the Tiny Tapeout precheck's power-pin rules")
    print(f"  layer            = {POWER_PIN_LAYER}")
    print(f"  min width        = {POWER_PIN_MIN_WIDTH_UM} um")
    print(f"  max die-edge inset = {POWER_PIN_MAX_INSET_UM} um")
    print()

    if not args.pdk_root:
        print("NOTE  no --pdk-root and no PDK_ROOT in the environment")
        print("      skipping the geometry check; the config guard in")
        print("      tools/check_config_merge.py covers the values")
        return 0

    site_h, site_w, path = read_site(args.pdk_root)
    if site_h is None:
        print(f"NOTE  could not read the SITE definition under {args.pdk_root}")
        print("      skipping the geometry check")
        return 0

    print(f"site (from {path}):")
    print(f"  height = {site_h} um")
    print(f"  width  = {site_w} um")
    print()

    vertical_inset = site_h * VERTICAL_MARGIN_MULT
    horizontal_inset = site_w * HORIZONTAL_MARGIN_MULT

    print(f"margins: vertical x{VERTICAL_MARGIN_MULT}, "
          f"horizontal x{HORIZONTAL_MARGIN_MULT}")
    print(f"  vertical inset   = {vertical_inset:.2f} um")
    print(f"  horizontal inset = {horizontal_inset:.2f} um")
    print()

    failed = False

    if vertical_inset > POWER_PIN_MAX_INSET_UM:
        print(f"FAIL  the vertical inset is {vertical_inset:.2f} um, over the "
              f"{POWER_PIN_MAX_INSET_UM} um limit")
        print("      The precheck will report 'Port VGND is too far from "
              "bottom edge")
        print("      of module' and 'too far from top edge of module'.")
        print("      The largest vertical margin that passes on this PDK is "
              f"{int(POWER_PIN_MAX_INSET_UM // site_h)}.")
        failed = True
    else:
        print(f"PASS  the vertical inset is {vertical_inset:.2f} um, inside "
              f"the {POWER_PIN_MAX_INSET_UM} um limit")

    if horizontal_inset > POWER_PIN_MAX_INSET_UM:
        print(f"FAIL  the horizontal inset is {horizontal_inset:.2f} um, over "
              f"the {POWER_PIN_MAX_INSET_UM} um limit")
        failed = True
    else:
        print(f"PASS  the horizontal inset is {horizontal_inset:.2f} um, inside "
              f"the {POWER_PIN_MAX_INSET_UM} um limit")

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
