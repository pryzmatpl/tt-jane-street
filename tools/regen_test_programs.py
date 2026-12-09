#!/usr/bin/env python3
"""Regenerate the cocotb test programs in test/test.py from the assembler.

The programs used to be hand-written hex words, and they drifted: the
encoder moved the delay field and the side-set mask, and the old words
stopped meaning what the comments said. Generating them from
tools/jas.py means they cannot drift again.

    python3 tools/regen_test_programs.py
"""
import subprocess
import sys
import os
import re

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
JAS = os.path.join(REPO, "tools", "jas.py")

# The programs, in the order their program lists appear in test/test.py.
# Each entry is (source, comment lines).
PROGRAMS = [
    # test_a_program_drives_the_protocol_pin
    ("""loop:
side tx0, 0
delay 3
side tx0, 1
delay 7
jmp loop
""", ["side TX0, 0   -- the side-set, mask pin 0, value 0",
      "delay 3",
      "side TX0, 1   -- the side-set, mask pin 0, value 1",
      "delay 7",
      "jmp loop"]),

    # test_a_different_program_gives_a_different_waveform
    ("""loop:
side tx0, 1
delay 7
side tx0, 0
delay 3
jmp loop
""", ["side TX0, 1",
      "delay 7",
      "side TX0, 0",
      "delay 3",
      "jmp loop"]),

    # test_the_engine_does_not_run_before_it_is_enabled
    ("""loop:
side tx0, 0
delay 3
side tx0, 1
delay 7
jmp loop
""", ["side TX0, 0",
      "delay 3",
      "side TX0, 1",
      "delay 7",
      "jmp loop"]),

    # test_disabling_the_engine_stops_the_pins
    ("""loop:
side tx0, 0
delay 3
side tx0, 1
delay 7
jmp loop
""", ["side TX0, 0",
      "delay 3",
      "side TX0, 1",
      "delay 7",
      "jmp loop"]),
]


def assemble(src):
    tmp = "/tmp/_jas_prog.asm"
    open(tmp, "w").write(src)
    out = subprocess.run([sys.executable, JAS, tmp, "-o", "/tmp/_jas_prog.hex"],
                         capture_output=True, text=True)
    if out.returncode != 0:
        raise SystemExit("jas failed: " + out.stderr)
    return [l.strip() for l in open("/tmp/_jas_prog.hex") if l.strip()]


def block(words, comments):
    """Render a program as a python list, with the comments beside it."""
    lines = []
    ci = 0
    for i, w in enumerate(words):
        if i % 2 == 0 and ci < len(comments):
            lines.append("        # " + comments[ci])
            ci += 1
        lines.append("        0x%s," % w)
    return "\n".join(lines)


def main():
    p = os.path.join(REPO, "test", "test.py")
    s = open(p, encoding="utf-8").read()

    pat = re.compile(r"(    program = \[\n)(.*?)(\n    \])", re.S)
    matches = list(pat.finditer(s))
    if len(matches) != len(PROGRAMS):
        raise SystemExit("found %d program lists, have %d programs"
                         % (len(matches), len(PROGRAMS)))

    # Replace from the back, so the earlier offsets stay valid.
    for m, (src, comments) in reversed(list(zip(matches, PROGRAMS))):
        new = block(assemble(src), comments)
        s = s[:m.start(2)] + new + s[m.end(2):]

    open(p, "w", encoding="utf-8").write(s)
    print("regenerated %d test programs in test/test.py" % len(matches))


if __name__ == "__main__":
    main()
