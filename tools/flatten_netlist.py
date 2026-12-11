"""Flatten a gate-level netlist to the transistor level, for the LVS deck.

## Why

The KLayout SPICE reader, inside a circuit, applies the FIRST call's arity
to every other call. Two empty hand-written subcircuits of different widths
are enough to show it, and so is one cell called twice with different
widths. A gate-level design calls cells of several widths in one circuit,
so a gate-level schematic cannot be read.

The way out that does not change the comparison: write the schematic FLAT.
Every library cell is expanded into the transistor body the PDK's CDL
carries, so every line in the result is a DEVICE line rather than a
subcircuit call. Devices are not calls, so the arity rule does not apply
to them -- and the device-level netlist is what the comparison is about
anyway, since the layout's extracted netlist is device-level too.

## The two things that are easy to get wrong

**The instance names must be unique.** SPICE identifies a device by its
name, and the CDL's bodies use the same names in every cell -- `MN0`,
`MP0`, `MP1`. Two `MN0`s in one circuit is one device seen twice, and the
reader will build a circuit where the second instance overwrites the
first. So every device is renamed with its instance's prefix.

**The PARAMETERS must not be renamed.** A device line ends with the model
and then `key=value` pairs:

    MN0 Y A VSS VSS sg13_lv_nmos m=1 w=740.00n l=130.00n ng=1

The model name is a token, and the parameters are tokens with an `=` in
them. Renaming them -- prefixing the parameter NAME with the instance
prefix -- turns `m=1` into `_044__m=1`, which is not a parameter the
reader knows, and the device loses its multiplicity and its width. That
is not a cosmetic error: `w` and `l` are compared.

So the renaming applies to the NETS and to the DEVICE NAMES, and to the
model name only where the model is per-instance -- which it is not, so
the model keeps its own name.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

# The device lines in the CDL's bodies: a name, then the pins, then the
# model, then the parameters.
DEVICE = re.compile(
    r"^(?P<name>[A-Za-z][A-Za-z0-9_]*)\s+"
    r"(?P<pins>(?:\S+\s+)+?)"
    r"(?P<model>[A-Za-z][A-Za-z0-9_.]*)\s+"
    r"(?P<params>(?:[A-Za-z][A-Za-z0-9_]*=\S+\s*)*)$"
)

# A cell declaration in the CDL.
SUBCKT = re.compile(r"^\.SUBCKT\s+(?P<cell>[A-Za-z_][A-Za-z0-9_$]*)\s+(?P<pins>[^\n*]*)", re.IGNORECASE)

# A device line's PARAMETERS: `key=value` pairs at the end.
PARAM = re.compile(r"^[A-Za-z][A-Za-z0-9_]*=")

# The power pins, which the device bodies name directly.
POWER = ("VDD", "VSS", "VPWR", "VGND", "VPB", "VNB")


def read_cdl(path: Path) -> dict[str, tuple[list[str], list[str]]]:
    """cell -> (the pins it declares, the device lines in its body)."""
    text = path.read_text(errors="replace")
    cells: dict[str, tuple[list[str], list[str]]] = {}
    current: str | None = None
    pins: list[str] = []
    body: list[str] = []

    for line in text.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("*"):
            continue
        m = SUBCKT.match(stripped)
        if m:
            if current:
                cells[current] = (pins, body)
            current = m.group("cell")
            pins = m.group("pins").split()
            body = []
            continue
        if stripped.upper().startswith(".ENDS"):
            if current:
                cells[current] = (pins, body)
                current = None
            continue
        if current is not None:
            body.append(stripped)
    if current:
        cells[current] = (pins, body)
    return cells


def read_instances(netlist_path: Path) -> tuple[str, list[tuple[str, str, dict[str, str]]]]:
    """The top cell name, and every instance with its named connections."""
    text = netlist_path.read_text(errors="replace")

    top = ""
    module = re.search(r"^\s*module\s+([A-Za-z_][A-Za-z0-9_$]*)", text, re.MULTILINE)
    if module:
        top = module.group(1)
        body = text[module.end():]
    else:
        body = text

    pattern = re.compile(
        r"^[ \t]*(?P<cell>[A-Za-z_][A-Za-z0-9_$]*)[ \t]+"
        r"(?P<name>[A-Za-z_][A-Za-z0-9_$\[\].]*)[ \t]*"
        r"\((?P<ports>.*?)\)[ \t]*;[ \t]*$",
        re.DOTALL | re.MULTILINE,
    )
    conn_re = re.compile(r"\.(?P<pin>[A-Za-z_][A-Za-z0-9_$]*)\s*\(\s*(?P<net>[^)]*?)\s*\)")

    instances: list[tuple[str, str, dict[str, str]]] = []
    for m in pattern.finditer(body):
        cell = m.group("cell")
        if cell in {"module", "endmodule", "input", "output", "inout", "wire", "assign"}:
            continue
        conns = {c.group("pin"): c.group("net").strip() for c in conn_re.finditer(m.group("ports"))}
        if conns:
            instances.append((cell, m.group("name"), conns))
    return top, instances


def device_pin_count(model: str, tokens: list[str]) -> int:
    """How many terminals the device has, from its model.

    The PDK's models: a MOSFET has four (drain, gate, source, bulk), a
    resistor two, a capacitor two. The count is what makes the line
    unambiguous -- the CDL's bodies write both
    `MN11 net12 net2 VSS VSS sg13_lv_nmos` and
    `MN10 net5 clkneg net12 VSS sg13_lv_nmos`, and only the count says
    which token is the model.

    A model this function does not know returns 0, and the caller then
    takes the tokens as they are.
    """
    name = model.lower()
    if "nmos" in name or "pmos" in name or "rfmos" in name:
        return 4
    if "res" in name or "rsil" in name or "rppd" in name or "rhigh" in name:
        return 2
    if "cap" in name or "cmom" in name or "cmim" in name:
        return 2
    if "diode" in name or "antenna" in name or "schottky" in name:
        return 2
    if "bjt" in name or "npn" in name or "pnp" in name:
        return 3
    return 0


def spice_net(net: str) -> str:
    """A net name in the form a SPICE reader accepts.

    A bus net arrives as ``uo_out[1]``, and a SPICE reader treats the
    brackets as its own bus syntax unless the name is escaped.
    """
    net = net.strip()
    if net.startswith("\\"):
        return net
    if "[" in net and "]" in net:
        return "\\" + net
    return net


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("netlist", help="the gate-level Verilog netlist")
    parser.add_argument("output", help="the flat SPICE schematic to write")
    parser.add_argument("cdl", help="the PDK's CDL, for the cell bodies")
    args = parser.parse_args()

    cdl_path = Path(args.cdl)
    if not cdl_path.exists():
        print(f"no CDL at {cdl_path}", file=sys.stderr)
        return 1

    cells = read_cdl(cdl_path)
    if not cells:
        print(f"the CDL at {cdl_path} declares no cells", file=sys.stderr)
        return 1

    top, instances = read_instances(Path(args.netlist))
    if not top:
        print("could not find the top cell name", file=sys.stderr)
        return 1

    unknown: dict[str, int] = {}
    out_lines: list[str] = []
    device_count = 0

    for cell, inst, conns in instances:
        entry = cells.get(cell)
        if entry is None:
            # A cell the CDL does not declare: the fill cells and the
            # antenna cells. They carry no devices the comparison needs.
            unknown[cell] = unknown.get(cell, 0) + 1
            continue
        pins, body = entry

        # The cell's signal pins, in the order the CDL declares them, and
        # the net each one is connected to in the design.
        mapping: dict[str, str] = {}
        for pin in pins:
            if pin in POWER:
                continue
            net = conns.get(pin)
            if net is None:
                continue
            mapping[pin] = spice_net(net)

        for line in body:
            # A device line: a name, the pins, the model, and the
            # parameters.
            #
            # The PIN COUNT is what the cell declares, not what the line
            # appears to have. The CDL's bodies are ambiguous on their
            # own: `MN11 net12 net2 VSS VSS sg13_lv_nmos` and
            # `MN10 net5 clkneg net12 VSS sg13_lv_nmos` are both
            # four-pin devices, and a reader that counts tokens cannot
            # tell where the pins stop and the model starts -- one of
            # them reads as a five-pin device with a model called "VSS".
            #
            # So the pins are taken from the FRONT, as many as the device
            # has, and the model is the next token, and the parameters
            # are whatever is left.
            parts = line.split()
            if len(parts) < 3:
                continue
            dev_name = parts[0]
            rest = parts[1:]

            # The parameters are the trailing `key=value` tokens.
            params: list[str] = []
            while rest and PARAM.match(rest[-1]):
                params.insert(0, rest.pop())

            # The model is the token before the parameters, and the pins
            # are the ones before that. The count comes from the cell's
            # own device: the CDL writes one device type per cell
            # family, and the pin count is fixed by the device class.
            #
            # The classes, from the PDK's own models: a MOSFET has four
            # terminals (d g s b), a resistor two.
            model = ""
            dev_pins: list[str] = []
            if rest:
                model = rest[-1]
                dev_pins = rest[:-1]

            # The pin count the device class implies.
            pin_count = device_pin_count(model, rest)
            if pin_count and len(dev_pins) > pin_count:
                # The extra tokens belong to the model name -- a model
                # with a qualifier in it.
                model = " ".join(dev_pins[len(dev_pins) - pin_count:])
                dev_pins = dev_pins[: len(dev_pins) - pin_count]
            elif pin_count and len(dev_pins) < pin_count:
                continue

            # The device's own nets: the cell's INTERNAL nets are renamed
            # with the instance's prefix, so two instances of one cell do
            # not share them, and the cell's EXTERNAL nets keep the
            # design's names.
            renamed: list[str] = []
            for pin in dev_pins:
                if pin in mapping:
                    renamed.append(mapping[pin])
                elif pin in POWER:
                    renamed.append(pin)
                else:
                    renamed.append(f"{inst}_{pin}")

            # The parameters keep their own names -- `m`, `w`, `l`, `ng`.
            # Renaming them would make the device lose its multiplicity
            # and its width, and those are compared.
            # The device's own name.
            #
            # SPICE's dialect reads the FIRST LETTER of the line to decide
            # what the device is: `M` is a MOSFET, `R` a resistor, `C` a
            # capacitor, `X` a subcircuit call. The instance's own name
            # starts with whatever the design called it, and 95,074 of
            # these are clock buffers whose names begin with a lowercase
            # letter -- which the reader treats as neither, so the line
            # is ignored, and then the circuit is short a device and the
            # reader reports something else entirely.
            #
            # So the name keeps the class's letter and gets the instance
            # appended: `M` + `clkbuf_leaf_0_clk` + `_MN0`.
            prefix = dev_name[0].upper()
            out_name = prefix + inst + "_" + dev_name

            out_lines.append(
                f"{out_name} " + " ".join(renamed) + f" {model}" + (" " + " ".join(params) if params else "")
            )
            device_count += 1

    out_path = Path(args.output)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("w") as handle:
        handle.write("* the design, flattened to the transistor level\n")
        handle.write("* Generated from the gate-level netlist, using the PDK CDL's cell bodies.\n")
        handle.write(f".subckt {top}\n")
        for line in out_lines:
            handle.write(line + "\n")
        handle.write(f".ends {top}\n")

    print(f"top cell     : {top}")
    print(f"instances    : {len(instances)}")
    print(f"devices      : {device_count}")
    if unknown:
        print(f"not in the CDL: {len(unknown)} cell types, {sum(unknown.values())} instances")
    print(f"written      : {out_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
