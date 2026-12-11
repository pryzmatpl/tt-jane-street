# LVS: the comparison now runs, and what it took to get there

**Status: the deck runs.** Whether the comparison *passes* is a separate
question, answered by the deck's own output. This note records the path,
because three separate things were wrong and each one looked like the whole
problem.

## 1. The die was being checked against the wrong PDK

The Jane Street chip is built against **ihp-sg13cmos5l**. PhotonIP carried no
profile for it, so the die was detected as `ihp-sg13g2` — the only IHP
profile on the machine.

The reason is not a bug in the detection. The SG13 variants share their GDS
layer numbers:

| layer | meaning | sg13g2 | sg13cmos5l |
|---|---|---|---|
| 1 | Activ | ✓ | ✓ |
| 5 | GatPoly | ✓ | ✓ |
| 8 | Metal1 | ✓ | ✓ |
| 10 | Metal2 | ✓ | ✓ |
| 30 | Metal3 | ✓ | ✓ |
| 50 | Metal4 | ✓ | ✓ |
| 126 | TopMetal1 | ✓ | ✓ |
| **125** | **TopVia1** | **—** | **✓** |

So the metal stack identifies the *family* and not the *variant*. The
discriminator is **TopVia1 at layer 125**, which sg13cmos5l has and sg13g2
does not have at all. The Jane Street die draws it — two shapes on 125/0 —
which is now how it is identified.

Registering the variant (commit `e95348334`) also fixed the deck layout. Its
absence had a worse effect than a mislabelled report: the deck builder fell
back to the sg13g2 layout and said

> the ihp-sg13g2 deck is not on this host

which sends the reader looking for a PDK that was never the one in play,
while the sg13cmos5l LVS deck sat present and runnable.

## 2. The PDK tree on this host was half a tree

The sg13cmos5l PDK is a *derived* tree: it carries **611 symlinks** pointing
at a sibling `ihp-sg13g2` tree, which was never copied alongside it. Every
one of those links dangled.

Most of them are xyce/spice models and do not affect layout. One does:

```
libs.tech/klayout/tech/lvs/rule_decks/sram_integration.lvs
  -> ../../../../../../ihp-sg13g2/libs.tech/klayout/tech/lvs/rule_decks/sram_integration.lvs
```

The LVS deck includes that file, so the deck failed with

```
Unable to open file: .../lvs/rule_decks//sram_integration.lvs
```

before it compared anything — and the failure read like a broken PDK install
rather than an incomplete one.

The repair is to put the complete sg13g2 tree where the links expect it, as a
sibling of the sg13cmos5l tree in the PDK root. `tools/repair_pdk_root.sh`
does that. A complete sg13g2 tree exists on this host with zero broken
links; after the repair, 353 links remain broken and every one of them is an
xyce/spice model that the layout flow does not read.

This is a PDK-**assembly** repair. It changes no design, no netlist and no
GDS.

## 3. The deck needs a netlist to compare against

The first successful invocation warned:

> No netlist was provided and --net_only was not set. LVS comparison is
> disabled for this run; forcing --net_only behavior.

That is the deck refusing to do a layout-only run and call it a comparison.
It is the right refusal: a layout-only extraction proves the layout is
self-consistent, not that it matches the design. **The comparison needs the
schematic netlist passed in**, and that argument is still to be supplied for
a genuine result.

## What the run actually did

With the tool present, the deck located and the PDK tree repaired, the
extraction ran: connectivity setup, then device extraction for every class
the PDK knows — NMOS-LV, NMOS-HV, PMOS-LV, PMOS-HV, the RF MOSFETs, the
BJTs, the diodes, and the resistors — with memory climbing from 2.5 GB to
3.6 GB over the run.

**That is a real extraction, not a stub.** The log grew past 32 KB where the
failing invocation stopped at 3.9 KB.

## What is NOT claimed

- **No LVS result is claimed here.** The comparison has not been shown to
  pass. What is established is that the deck runs, that it extracts the
  design, and that the two reasons it could not run have been fixed.
- The netlist argument is not yet wired, so the run is currently a
  layout-only extraction rather than a comparison.
- The remaining 353 broken symlinks are unfixed. They are spice models and
  do not affect layout, but "does not affect layout" is an argument, not a
  measurement.

## How it is run

```bash
bash tools/repair_pdk_root.sh      # assemble the PDK tree
bash tools/run_lvs_comparison.sh   # stage the release and run the deck
```

The deck is the PDK's own (`sg13cmos5l.lvs`), run through the PDK's own
runner (`run_lvs.py`), which is what sets the deck's `$schematic` variable.
PhotonIP ships no runner for this PDK on purpose.
