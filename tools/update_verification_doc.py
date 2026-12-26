#!/usr/bin/env python3
"""Add the CI's gate-level result to docs/VERIFICATION.md.

Written as a script because the text contains backticks and quotes
that an inline heredoc through a filter mangles.
"""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
DOC = ROOT / "docs" / "VERIFICATION.md"

OLD = """**The post-synthesis netlist -- the thing that will actually be
fabricated -- computes the same function as the RTL, and a different
program produces a different waveform in the netlist too.** That is
the property that matters, and it is now measured rather than
suspected."""

NEW = """**The post-synthesis netlist -- the thing that will actually be
fabricated -- computes the same function as the RTL, and a different
program produces a different waveform in the netlist too.** That is
the property that matters, and it is now measured rather than
suspected.

### The CI's own gate-level test

The Tiny Tapeout CI has a `gl_test` job, and it runs the cocotb
testbench against the gate-level netlist. It does this:

    cp tt_submission/*.v test/gate_level_netlist.v
    cd test
    make clean
    GATES=yes make

**The test Makefile had no `GATES` mode at all**, so that job would
have run the RTL simulation and reported it as a gate-level test --
worse than not running it, because the job would be green and mean
nothing.

The Makefile now understands `GATES=yes`, and it means three things:
the cell models are patched first, the gate-level netlist is linked
instead of the RTL, and the SAME testbench is used -- because a
gate-level run that checks a different property than the RTL run says
nothing about the RTL.

Against the post-synthesis netlist:

    test.test_reset_gives_a_known_state                        PASS
    test.test_a_program_drives_the_protocol_pin                PASS
    test.test_a_different_program_gives_a_different_waveform   PASS
    test.test_the_engine_does_not_run_before_it_is_enabled     PASS
    test.test_disabling_the_engine_stops_the_pins              PASS

    TESTS=5 PASS=5 FAIL=0 SKIP=0

So the competition's own definition of a protocol emulator -- that
someone can write a brand new program for the chip after it has been
made, and have it speak a protocol nobody planned for -- is checked
on the netlist that will be fabricated, and it holds."""


def main() -> int:
    text = DOC.read_text()
    if NEW in text:
        print("already there")
        return 0
    if OLD not in text:
        print("FAIL  the anchor text is not in the document")
        return 1
    DOC.write_text(text.replace(OLD, NEW, 1))
    print("ok")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
