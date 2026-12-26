#!/usr/bin/env python3
"""Patch the IHP standard-cell models for a functional gate-level simulation.

WHAT IT PATCHES, AND WHY

The IHP cell models declare the "delayed" copies of every signal and
expect the `specify` block's timing checks to drive them:

    wire delayed_D, delayed_RESET_B, delayed_CLK;
    not (int_fwire_r, delayed_RESET_B);
    ihp_dff_r (int_fwire_IQ, power_aware_notifier, delayed_CLK, delayed_D, ...);

Icarus Verilog does not implement those timing checks and says so once per
cell. So the delayed copies are declared and NEVER DRIVEN, and an undriven
wire is `x`.

And `x` in these three places is fatal:

  * delayed_CLK = x     -> the flip-flop never sees a clock edge.
  * delayed_RESET_B = x -> `not (x)` = x, so the primitive's reset input
    is x, and its truth table leaves the output x.
  * delayed_D = x       -> the data input is x.

Every register in the design is therefore permanently `x` and every output
reads `x`. A gate-level run fails at its FIRST check -- the reset check
expects `uo_out[1] == 0` and reads `x` -- which looks exactly like a
design bug and is not one.

The same applies to `reg notifier;`: it is fed to the primitives as their
clock-enable input and nothing drives it either.

THE FIX

Tie each delayed signal to its undelayed source (the name without the
`delayed_` prefix), and tie the notifier to 1. A simulation with no timing
annotation should behave as a zero-delay simulation, and the `delayed_`
names exist so a simulator WITH timing support can substitute an annotated
version.

The PDK is the foundry's and is NOT modified. The models are copied to a
scratch directory and patched there.

THE SPECIFY BLOCKS HAVE TO GO AS WELL

Tying the delayed signals is NECESSARY but not SUFFICIENT. The models
also carry a `specify` block with timing checks:

    specify
        (negedge RESET_B => (Q+:1'b0)) = 0;
        (posedge CLK => (Q+:D)) = 0;
        $setuphold (posedge CLK, posedge D, 0, 0, notifier,,, delayed_CLK, delayed_D);
        ...
    endspecify

Icarus DOES evaluate those timing checks, and a `$setuphold` check that
fires drives the notifier to `x`. The notifier is the primitives'
clock-enable input, so an x there makes the primitive's output x -- and
the output of a flip-flop is x, so every register in the design is x,
and every output reads x.

That was measured, not assumed:

  * the bare UDP primitive, driven by hand:            q=1 after an edge
  * the model WITH its specify block, patched:          q=x
  * the SAME model with the specify block removed:      q=1 after an edge

So the patcher removes the specify blocks as well. A functional
simulation has no timing to check, and a timing check in a
functional simulation can only produce noise.

WHY A SCRIPT AND NOT A SED

Because the declarations list SEVERAL signals on one line, in varying
combinations:

    wire delayed_D, delayed_RESET_B, delayed_CLK;
    wire delayed_D, delayed_SCD, delayed_SCE, delayed_RESET_B, delayed_CLK;

A one-line sed cannot turn those into valid assignments without knowing
which undelayed signal each name corresponds to. This script reads each
declaration, and for every name it finds emits an assignment from the
matching source signal.

The script FAILS LOUDLY if it patches nothing, so a change in the cell
models cannot silently turn this into a no-op -- which would look like a
passing simulation of a design that was never actually simulated.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

# `wire delayed_A, delayed_B, delayed_C;` on one line.
DECL = re.compile(r"^(\s*)wire\s+((?:delayed_[A-Za-z_][A-Za-z0-9_]*\s*,?\s*)+);")
# `reg notifier;`
NOTIFIER = re.compile(r"^(\s*)reg\s+notifier\s*;")
# `specify` ... `endspecify`
SPECIFY = re.compile(r"^\s*specify\s*$")
ENDSPECIFY = re.compile(r"^\s*endspecify\s*$")


def patch(text: str) -> tuple[str, int, int, int]:
    """Return the patched text and the three counts.

    The counts are the delayed signals tied, the notifiers tied, and
    the specify blocks removed. The caller checks all three, because a
    patch that silently stops matching would simulate a design that
    was never actually simulated.
    """
    out: list[str] = []
    delayed_hits = 0
    notifier_hits = 0
    specify_hits = 0

    in_specify = False

    for line in text.splitlines(keepends=True):
        stripped = line.rstrip("\n")

        # Inside a specify block, the lines are dropped. The block is
        # replaced by a comment so that a reader of the patched file
        # can see that something was removed and why.
        if in_specify:
            if ENDSPECIFY.match(stripped):
                in_specify = False
                out.append(
                    "    // the specify block was removed: its timing checks\n"
                    "    // drive the notifier to x, which makes every\n"
                    "    // register x. See test/patch_cell_models_for_sim.py.\n"
                )
                specify_hits += 1
            continue

        if SPECIFY.match(stripped):
            in_specify = True
            continue

        m = NOTIFIER.match(stripped)
        if m:
            out.append(f"{m.group(1)}reg notifier = 1'b1;\n")
            notifier_hits += 1
            continue

        m = DECL.match(stripped)
        if m:
            indent = m.group(1)
            names = [n.strip() for n in m.group(2).split(",") if n.strip()]
            # Every name must be a delayed_ signal.
            if all(n.startswith("delayed_") for n in names) and names:
                out.append(stripped + "\n")
                for n in names:
                    source = n[len("delayed_") :]
                    out.append(f"{indent}assign {n} = {source};\n")
                    delayed_hits += 1
                continue

        out.append(line)

    if in_specify:
        raise SystemExit(
            "FAIL  the cell models have a 'specify' block with no "
            "'endspecify' -- the models changed shape, and the patched "
            "file would be truncated"
        )

    return "".join(out), delayed_hits, notifier_hits, specify_hits


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--in", dest="src", required=True)
    ap.add_argument("--out", dest="dst", required=True)
    args = ap.parse_args()

    src = Path(args.src)
    dst = Path(args.dst)
    text = src.read_text(encoding="utf-8", errors="replace")

    patched, delayed_hits, notifier_hits, specify_hits = patch(text)
    dst.write_text(patched, encoding="utf-8")

    print(f"delayed signals tied: {delayed_hits}")
    print(f"notifiers tied:       {notifier_hits}")
    print(f"specify blocks removed: {specify_hits}")

    if delayed_hits == 0 or notifier_hits == 0 or specify_hits == 0:
        print(
            "FAIL  the patch matched nothing -- the cell models changed shape, "
            "and a gate-level run would silently simulate an undriven netlist",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
