#!/usr/bin/env python3
"""Restore the doubled dollar signs in the gate-level cocotb target.

WHY THIS EXISTS

In a Makefile, `$$` is an escaped `$`: make expands `$$` to a literal
`$` and passes it to the shell, and the shell then expands it. A
recipe that captures a command's output needs `$$(...)`:

    CM=$$($(PYTHON) script.py)

which the shell sees as `CM=$(python3 script.py)`.

Writing that through an editor that "helpfully" normalises `$$` to `$`
breaks it in a way that is very hard to see: make expands `$(PYTHON
...)` as a make variable -- and there is no variable with that name,
so it expands to the empty string, and the recipe becomes

    CM=()

which is a SYNTAX ERROR, not an empty value. The error says:

    make[1]: M/Makefile.sim: No such file or directory

which reads like the cocotb Makefile is missing, and it is not: the
command that was supposed to find it never ran.

So this script puts the doubled dollars back, and it CHECKS that they
are there afterwards -- because the failure mode is silent enough
that a person would not think to look for it.

Usage:
    python3 tools/fix_makefile_dollars.py [--check]
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
MAKEFILE = ROOT / "test" / "Makefile"

# The lines that need a doubled dollar sign, and what they should say.
#
# The pattern is: a shell command substitution or a shell variable
# reference inside a recipe. make expands `$(` as a variable reference,
# so a shell one has to be written `$$(`.
NEEDED = [
    ("    CM=$(", "    CM=$$("),
    ("    export PYTHONPATH=$(ROOT)/test:$PYTHONPATH && \\",
     "    export PYTHONPATH=$(ROOT)/test:$$PYTHONPATH && \\"),
    ("    SRC=$(", "    SRC=$$("),
    ("    $(MAKE) -f $CM/Makefile.sim", "    $(MAKE) -f $$CM/Makefile.sim"),
    ('        VERILOG_SOURCES="$SRC"', '        VERILOG_SOURCES="$$SRC"'),
]


def main() -> int:
    check_only = "--check" in sys.argv

    text = MAKEFILE.read_text()
    fixed = text

    for old, new in NEEDED:
        # Only the FIRST occurrence after the gate target, so the RTL
        # target's own lines are left alone -- they were correct
        # before this script existed.
        idx = fixed.find("test-cocotb-gates:")
        if idx == -1:
            print("FAIL  the gate-level cocotb target is not in the Makefile")
            return 1
        head, tail = fixed[:idx], fixed[idx:]
        if old in tail:
            tail = tail.replace(old, new, 1)
            fixed = head + tail

    if check_only:
        missing = [new for old, new in NEEDED if new not in fixed]
        if missing:
            print("FAIL  these lines are missing their doubled dollar signs:")
            for m in missing:
                print(f"  {m.strip()}")
            return 1
        print("PASS  the gate-level target's dollar signs are right")
        return 0

    if fixed != text:
        MAKEFILE.write_text(fixed)
        print("fixed the doubled dollar signs in test/Makefile")
    else:
        print("nothing to fix")

    # Verify.
    missing = [new for old, new in NEEDED if new not in fixed]
    if missing:
        print()
        print("FAIL  these lines are still missing their doubled dollar signs:")
        for m in missing:
            print(f"  {m.strip()}")
        return 1
    print("PASS  the gate-level target's dollar signs are right")
    return 0


if __name__ == "__main__":
    sys.exit(main())
