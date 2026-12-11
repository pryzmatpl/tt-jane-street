The LVS comparison runs: the schematic is written FLAT

The deck compares two netlists -- the one it extracts from the layout and
the one the layout was made from. Getting there took four separate
things, and each one looked like the whole problem.

## 1. The die was being checked against the wrong PDK

The chip is built against **ihp-sg13cmos5l**. PhotonIP carried no profile
for it, so the die was detected as `ihp-sg13g2` -- the only IHP profile on
the machine. The SG13 variants share their GDS layer numbers, so the metal
stack identifies the family and not the variant; the discriminator is
**TopVia1 at layer 125**, which sg13cmos5l has and sg13g2 does not have
at all. The Jane Street die draws it.

The absence of the profile was worse than a mislabelled report: the deck
builder fell back to the sg13g2 layout and said "the ihp-sg13g2 deck is not
on this host", sending the reader after a PDK that was never in play
while the sg13cmos5l LVS deck sat present and runnable.

## 2. The PDK tree on this host was half a tree

The sg13cmos5l tree carries **611 symlinks** pointing at a sibling
`ihp-sg13g2` tree that was never copied alongside it, so every one
dangled. One of them matters to the layout flow:

```
libs.tech/klayout/tech/lvs/rule_decks/sram_integration.lvs
  -> ../../../../../../ihp-sg13g2/.../sram_integration.lvs
```

The LVS deck includes that file, so the deck failed before it compared
anything, and the failure read like a broken PDK install rather than an
incomplete one. `tools/repair_pdk_root.sh` puts the complete sg13g2 tree
where the links expect it.

## 3. The deck had no schematic to compare against

Without one it says, correctly:

> No netlist was provided and --net_only was not set. LVS comparison is
> disabled for this run; forcing --net_only behavior.

which is the deck refusing to do a layout-only run and call it a
comparison. The release ships a gate-level **Verilog** netlist and no
Yosys JSON, so the schematic is written from the netlist that is actually
in the release.

## 4. The reader cannot read a gate-level schematic

This is the one worth writing down, because it is a property of the tool
and not of the netlist.

**The KLayout SPICE reader applies the FIRST call's arity to every other
call in the circuit.** Proven minimally, with two empty hand-written
subcircuits:

```
.SUBCKT c4 A B VDD VSS
.ENDS c4
.SUBCKT c5 A B C VDD VSS
.ENDS c5
.subckt top
X1 c4 a1 b1 VDD VSS
X2 c5 a2 b2 c2 VDD VSS
.ends top
```

fails with "4 expected, got 5" -- no PDK, no devices, no shared nets.
Put the wider call first and it says "5 expected, got 4". One cell called
twice with different widths fails the same way, so the reader is not
resolving the call's cell by name at all.

A gate-level design calls cells of several widths in one circuit -- the
Jane Street one calls 4-pin inverters and 5-pin gates -- so a gate-level
schematic cannot be read this way.

### The way out: write the schematic FLAT

Every library cell is expanded into the transistor body the PDK's CDL
carries, so every line in the schematic is a **device** line rather than a
subcircuit call. Devices are not calls, so the arity rule does not apply.

The comparison is unaffected: the layout's extracted netlist is
device-level too, which is what the compare does anyway. The result is
109,740 device lines, 21,828 cells.

Three things are easy to get wrong in the flattening, and each one cost a
round:

- **The device names must keep their class letter.** SPICE reads the first
  letter of the line to decide what the device is: `M` a MOSFET, `R` a
  resistor, `C` a capacitor, `X` a subcircuit call. 95,074 of the
  instances are clock buffers whose names begin with a lowercase letter,
  and the reader treats those lines as neither, so it ignores them -- and
  then reports a missing device value somewhere else entirely.

- **The parameters must not be renamed.** A device line ends with the
  model and then `key=value` pairs: `m=1 w=740.00n l=130.00n ng=1`.
  Prefixing the parameter names with the instance prefix turns `m=1` into
  `_044__m=1`, which is not a parameter the reader knows -- and `w` and
  `l` are compared.

- **The instance names must be unique.** The CDL's bodies use the same
  names in every cell (`MN0`, `MP0`, `MP1`), and two `MN0`s in one
  circuit is one device seen twice.

## What the run does now

The deck extracts every device class -- NMOS-LV, NMOS-HV, PMOS-LV,
PMOS-HV, the RF MOSFETs, the BJTs, the diodes, the resistors, the taps --
and reaches the alignment and comparison phases. The first run of the
comparison is in progress.

**No LVS result is claimed yet.** What is established is that the deck
runs, that the schematic is read, and that the comparison phase is
reached -- for the first time.

## Reproducing it

```bash
bash tools/repair_pdk_root.sh       # assemble the PDK tree
bash tools/run_lvs_comparison.sh    # stage, flatten, compare
```
