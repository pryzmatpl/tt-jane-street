"""Write the SOURCE SCHEMATIC for the Jane Street LVS comparison, in SPICE.

## Why this exists

The IHP SG13CMOS5L LVS deck compares two netlists: the one it EXTRACTS from
the layout, and the one the layout was made FROM. Its reader is a SPICE
reader, so the schematic has to be SPICE.

The Jane Street release ships a gate-level VERILOG netlist
(`nl/tt_um_jane_street.nl.v`) with 86,389 library cell instances -- that is
the design the layout was made from, in the only form the release carries.
So the netlist has to be translated.

PhotonIP's own writer (`write-lvs-schematic.py`) does this from a Yosys
JSON. That JSON is what the flow produces and does not ship. Running Yosys
to regenerate it needs the synthesis to be reproducible and the PDK's liberty
files to be present; this script instead translates the netlist that is
actually in the release, which is the artefact the comparison is about.

## The port ORDER is the vendor's

A subckt call is POSITIONAL: the order of the nets on the call is the order
the subckt declares. Verilog instances name their pins, so a direct
translation keeps the names -- but the CDL still has to agree on which pin is
which, and the pin list below comes from the PDK's own CDL so the two
cannot drift.

## The cell names are the LIBRARY cells

The netlist instantiates `sg13cmos5l_*` cells, and the PDK's CDL declares
those same cells. The translation is therefore a rename plus a reordering,
not a synthesis: every instance becomes one `.SUBCKT` call.
"""

from __future__ import annotations

import argparse
import os
import re
import sys
from pathlib import Path


# A Verilog instance:  <cell> <name> ( .pin(net), ... );
#
# The port list spans several lines, so the pattern is DOTALL and the cell
# name is anchored to the start of a line. MULTILINE matters here: without
# it the `^` anchor would only ever match the very first line of the file.
_INSTANCE = re.compile(
    r"^[ \t]*(?P<cell>[A-Za-z_][A-Za-z0-9_$]*)[ \t]+"
    r"(?P<name>[A-Za-z_][A-Za-z0-9_$\[\].]*)[ \t]*"
    r"\((?P<ports>.*?)\)[ \t]*;[ \t]*$",
    re.DOTALL | re.MULTILINE,
)

# A named connection:  .pin(net)
_CONN = re.compile(r"\.(?P<pin>[A-Za-z_][A-Za-z0-9_$]*)\s*\(\s*(?P<net>[^)]*?)\s*\)")


def spice_net(net: str) -> str:
    """A net name in the form a SPICE reader accepts.

    A bus net arrives from the Verilog netlist as ``uo_out[1]`` -- the
    brackets are SPICE's own bus syntax, so an unescaped one makes the
    reader parse the name as a bus reference and lose the net. The
    Verilog netlist already escapes the ones it needs with a backslash;
    those are kept, and the ones that are not get one.

    The reader matches the LAYOUT's net names against the SCHEMATIC's, so
    the two have to agree on the spelling. The layout's names come from
    the same netlist, so they carry the same escaping.
    """
    net = net.strip()
    if net.startswith("\\"):
        return net
    if "[" in net and "]" in net:
        return "\\" + net
    return net


def read_cdl_pins(cdl_path: Path) -> dict[str, list[str]]:
    """The pin order of every `.SUBCKT` in the PDK's CDL, in the PDK's order."""
    pins: dict[str, list[str]] = {}
    text = cdl_path.read_text(errors="replace")
    for match in re.finditer(
        r"^\.SUBCKT\s+(?P<cell>[A-Za-z_][A-Za-z0-9_$]*)\s+(?P<pins>[^\n*]*)",
        text,
        re.MULTILINE | re.IGNORECASE,
    ):
        cell = match.group("cell")
        names = match.group("pins").split()
        if cell not in pins:
            pins[cell] = names
    return pins


def read_verilog_instances(
    netlist_path: Path,
) -> tuple[str, list[tuple[str, str, dict[str, str]]]]:
    """The top cell name and every instance with its named connections."""
    text = netlist_path.read_text(errors="replace")

    top = ""
    module = re.search(r"^\s*module\s+([A-Za-z_][A-Za-z0-9_$]*)", text, re.MULTILINE)
    if module:
        top = module.group(1)

    # Instances only: skip the module header and the port declarations.
    body = text
    if module:
        body = text[module.end():]

    instances: list[tuple[str, str, dict[str, str]]] = []
    # An instance's port list spans several lines, so the scan is over the
    # WHOLE body rather than line by line: the cell name, the instance name
    # and the closing `);` are what bound it.
    for match in _INSTANCE.finditer(body):
        cell = match.group("cell")
        if cell in {"module", "endmodule", "input", "output", "inout", "wire", "assign"}:
            continue
        conns: dict[str, str] = {}
        for conn in _CONN.finditer(match.group("ports")):
            conns[conn.group("pin")] = conn.group("net").strip()
        if conns:
            instances.append((cell, match.group("name"), conns))
    return top, instances


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("netlist", help="the gate-level Verilog netlist")
    parser.add_argument("output", help="the SPICE schematic to write")
    parser.add_argument("cdl", help="the PDK's CDL, for the pin order")
    parser.add_argument("--pdk-root", default="", help="the PDK root, for the include path")
    parser.add_argument("--top", default="", help="the top cell name")
    args = parser.parse_args()

    netlist_path = Path(args.netlist)
    cdl_path = Path(args.cdl)
    out_path = Path(args.output)
    pdk_root = Path(args.pdk_root) if args.pdk_root else cdl_path.parent.parent.parent.parent.parent

    if not cdl_path.exists():
        print(f"no CDL at {cdl_path}", file=sys.stderr)
        return 1

    cdl_pins = read_cdl_pins(cdl_path)
    if not cdl_pins:
        print(f"the CDL at {cdl_path} declares no .SUBCKT", file=sys.stderr)
        return 1

    top, instances = read_verilog_instances(netlist_path)
    top = args.top or top
    if not top:
        print("could not find the top cell name", file=sys.stderr)
        return 1

    unknown: dict[str, int] = {}
    for cell, _name, _conns in instances:
        if cell not in cdl_pins:
            unknown[cell] = unknown.get(cell, 0) + 1

    out_path.parent.mkdir(parents=True, exist_ok=True)
    written = 0
    skipped: list[str] = []
    with out_path.open("w") as handle:
        handle.write("* Jane Street protocol emulator -- source schematic\n")
        handle.write(f"* Generated from {netlist_path.name} for the IHP SG13CMOS5L LVS deck\n")
        handle.write("* The pin order of every call is the PDK CDL's own order.\n")
        handle.write("* The cell DEFINITIONS come from the PDK's CDL, included below.\n\n")
        #
        # The cell definitions are INCLUDED, not written out.
        #
        # A SPICE reader that meets a call for a cell it has no definition
        # for stops with
        #
        #   Pin count mismatch between circuit definition and circuit call:
        #   4 expected, got 5 (definition maybe implicit somewhere before)
        #
        # -- and it is a confusing message, because the "definition" it
        # found was not the PDK's at all. The PDK's CDL declares every
        # library cell with its pins in order AND its transistor-level
        # body, and the deck's reader needs that body to bind the devices.
        # A schematic that carries only the calls cannot be compared.
        #
        # The path is the one the READER sees: the PDK is mounted at
        # /pdk/<provider> inside the container. It is QUOTED, because a
        # SPICE reader treats an unquoted "/" as the start of a comment.
        provider = pdk_root.name if pdk_root else "ihp-sg13cmos5l"
        rel = os.path.relpath(cdl_path, pdk_root) if pdk_root else cdl_path.name
        handle.write(f'.include "/pdk/{provider}/{rel}"\n\n')

        handle.write(f".subckt {top}\n")
        for cell, name, conns in instances:
            order = cdl_pins.get(cell)
            if order is None:
                skipped.append(cell)
                continue
            nets = []
            for pin in order:
                net = conns.get(pin)
                if net is None:
                    # A power pin the netlist does not name is legal: the
                    # deck's reader binds VDD/VSS from the CDL.
                    if pin in ("VDD", "VSS", "VPWR", "VGND", "VPB", "VNB"):
                        nets.append(pin)
                        continue
                    nets.append("UNCONNECTED")
                    continue
                nets.append(spice_net(net))
            handle.write(f"X{name} {cell} " + " ".join(nets) + "\n")
            written += 1
        handle.write(f".ends {top}\n")

    print(f"top cell      : {top}")
    print(f"instances     : {written}")
    print(f"cells in CDL  : {len(cdl_pins)}")
    print(f"include       : /pdk/{pdk_root.name}/{os.path.relpath(cdl_path, pdk_root)}")
    if unknown:
        print(f"NOT in the CDL: {len(unknown)} distinct cell types")
        for cell, count in sorted(unknown.items(), key=lambda kv: -kv[1])[:10]:
            print(f"    {cell} x{count}")
    print(f"written       : {out_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
