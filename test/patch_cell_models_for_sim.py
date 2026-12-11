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


def patch(text: str) -> tuple[str, int, int]:
    """Return the patched text, the delayed count, and the notifier count."""
    out: list[str] = []
    delayed_hits = 0
    notifier_hits = 0

    for line in text.splitlines(keepends=True):
        stripped = line.rstrip("\n")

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

    return "".join(out), delayed_hits, notifier_hits


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--in", dest="src", required=True)
    ap.add_argument("--out", dest="dst", required=True)
    args = ap.parse_args()

    src = Path(args.src)
    dst = Path(args.dst)
    text = src.read_text(encoding="utf-8", errors="replace")

    patched, delayed_hits, notifier_hits = patch(text)
    dst.write_text(patched, encoding="utf-8")

    print(f"delayed signals tied: {delayed_hits}")
    print(f"notifiers tied:       {notifier_hits}")

    if delayed_hits == 0 or notifier_hits == 0:
        print(
            "FAIL  the patch matched nothing -- the cell models changed shape, "
            "and a gate-level run would silently simulate an undriven netlist",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
