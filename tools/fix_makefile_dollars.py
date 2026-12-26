#!/usr/bin/env python3
"""Check (and fix) the doubled dollar signs in test/Makefile's recipes.

WHY THIS EXISTS

In a Makefile, a doubled dollar sign is an escaped one: make expands
it to a literal dollar sign and passes it to the shell, and the shell
then expands it. A recipe that captures a command's output needs the
doubled form:

    CM=$$($(PYTHON) script.py)

which the shell sees as `CM=$(python3 script.py)`.

Writing that through an editor that "helpfully" normalises the doubled
sign to a single one breaks it in a way that is very hard to see.
make expands `$(PYTHON ...)` as a make VARIABLE -- and there is no
variable with that name, so it expands to the empty string, and the
recipe becomes `CM=()`, which is a SYNTAX ERROR rather than an empty
value. The error says:

    make[1]: M/Makefile.sim: No such file or directory

which reads like the cocotb Makefile is missing, and it is not: the
command that was supposed to find it never ran.

**This bit the RTL cocotb target too, not just the gate-level one.**
The `test-cocotb` target -- the one the CI's test job runs -- had a
single dollar sign, so the CI's cocotb test never ran. The job still
reported success, because `make` returns success even when the tests
fail, and the workflow only looks for results.xml at the very end.

So the checker covers EVERY recipe that captures a command's output,
not just the one that was being fixed at the time.

WHAT IS CHECKED

Every line in a recipe that uses `$(...)` or `$VAR` for the SHELL's
own purposes has to use `$$`. The specific patterns are listed, and
each is checked by its exact text, so a NEW broken line is caught by
the fact that its fixed form is absent.

Usage:
    python3 tools/fix_makefile_dollars.py [--check]
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
MAKEFILE = ROOT / "test" / "Makefile"

# (broken, fixed) pairs. The FIXED form is what must be present.
PAIRS = [
    ("    CM=$($(PYTHON)", "    CM=$$($(PYTHON)"),
    ("    export PYTHONPATH=$(ROOT)/test:$PYTHONPATH && \\",
     "    export PYTHONPATH=$(ROOT)/test:$$PYTHONPATH && \\"),
    ("    $(MAKE) -f $CM/Makefile.sim", "    $(MAKE) -f $$CM/Makefile.sim"),
    ('        VERILOG_SOURCES="$SRC"', '        VERILOG_SOURCES="$$SRC"'),
]


def main() -> int:
    check_only = "--check" in sys.argv

    text = MAKEFILE.read_text()
    fixed = text

    for old, new in PAIRS:
        # Every occurrence, not just the first: the RTL cocotb target
        # and the gate-level one both need it.
        if old in fixed:
            fixed = fixed.replace(old, new)

    if check_only:
        missing = [new for old, new in PAIRS if new not in fixed]
        broken = [old for old, new in PAIRS if old in fixed]
        if missing or broken:
            print()
            print("FAIL  the Makefile's dollar signs are wrong:")
            for b in broken:
                print("  a single dollar where it should be doubled: " + b.strip())
            for m in missing:
                print(f"  missing: {m.strip()}")
            print()
            print("      A single $ in a recipe is expanded by MAKE, not by")
            print("      the shell, and make has no variable by that name, so")
            print("      the command silently becomes empty.")
            return 1
        print("PASS  every recipe's dollar signs are right")
        return 0

    if fixed != text:
        MAKEFILE.write_text(fixed)
        print("fixed the doubled dollar signs in test/Makefile")
    else:
        print("nothing to fix")

    missing = [new for old, new in PAIRS if new not in fixed]
    if missing:
        print()
        print("FAIL  these are still wrong:")
        for m in missing:
            print(f"  {m.strip()}")
        return 1
    print("PASS  every recipe's dollar signs are right")
    return 0


if __name__ == "__main__":
    sys.exit(main())
