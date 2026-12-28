#!/usr/bin/env python3
"""Tune the two halves of a paired program so their periods match.

A PAIRED program is two halves in two engines: one drives the data
line, one drives the clock line.  Nothing in the hardware forces the
two halves to agree, and if they do not, the data bit slides relative
to the clock edge and the slave samples the wrong bit -- with no error
anywhere, because every individual instruction worked.

So the periods are DERIVED from the instruction counts, and this script
MEASURES the result and checks it, rather than trusting the
arithmetic.

Usage:
    python3 tools/tune_pair.py programs/spi_pair.asm
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, HERE)

import jas      # noqa: E402
import engine   # noqa: E402


def half_words(asm, start, stop):
    """The words of one half, honouring the two-slot encoding: an
    instruction with an auxiliary word takes the next slot too.

    The half is REBASED: a JUMP inside it names an address in the
    ORIGINAL program, so when the half is sliced out and loaded into
    an engine on its own, every jump target has to be moved by the
    half's start address.  Without this the jump lands on the wrong
    word and the half runs off into whatever follows it.

    (This is the same rebasing the host has to do when it loads a
    program into an engine, and it is why a program's labels have to
    be known to the host.)
    """
    prog = []
    i = start
    while i < stop:
        w = asm.words.get(i, 0)
        if w & 1:
            prog.append(w)
            prog.append(asm.words.get(i + 1, 0))
            i += 2
        else:
            prog.append(w)
            i += 1

    # Rebase the jump targets.  A JMP is the only instruction with an
    # auxiliary word that is not a side-set, and its aux word holds
    # the target in its low six bits.
    out = []
    i = start
    while i < stop:
        w = asm.words.get(i, 0)
        out.append(w)
        if w & 1:
            aux = asm.words.get(i + 1, 0)
            if (w >> 24) & 0xFF == 0x80:          # OP_JMP
                target = aux & 0x3F
                aux = (aux & ~0x3F) | ((target - start) & 0x3F)
            out.append(aux)
            i += 2
        else:
            i += 1

    return out + [0] * (64 - len(out))


def measure(asm, data_label, clock_label, byte=0xA5):
    """Run the pair and measure:
       - the bits the data half drives, in order,
       - the period of the data half,
       - the period of the clock's rising edges,
       - how long the data bit is stable before each rising edge.
    """
    d = asm.labels[data_label]
    c = asm.labels[clock_label]
    dp = half_words(asm, d, c)
    cp = half_words(asm, c, 64)

    bank = engine.EngineBank([dp, cp])
    for e in bank.engines:
        e.enabled = True

    # The data half drives the OSR's bit 0, so the byte goes in
    # REVERSED for an LSB-first wire.
    r = 0
    for i in range(8):
        r = (r << 1) | ((byte >> i) & 1)
    bank.engines[0].osr = r

    # Record the OUT instants and the pin's level at each.
    driven = []
    out_cycles = []

    eng0 = bank.engines[0]
    orig_step = engine.Engine.step

    def traced_step(self):
        ir = self.mem[self.pc % engine.WORDS]
        op = (ir >> 24) & 0xFF
        before = self.osr
        orig_step(self)
        if op == engine.OP_OUT:
            out_cycles.append(self._cycle)
            driven.append(before & 1)

    engine.Engine.step = traced_step
    eng0._cycle = 0
    clock = []
    bank.run(4000, on_cycle=lambda cc, b: (
        setattr(eng0, "_cycle", cc + 1),
        clock.append(b.pin_level(1)),
    ))
    engine.Engine.step = orig_step

    edges = [i for i in range(1, len(clock))
             if clock[i - 1] == 0 and clock[i] == 1]

    data_period = (out_cycles[1] - out_cycles[0]) if len(out_cycles) > 1 else None
    clock_periods = [edges[i + 1] - edges[i] for i in range(len(edges) - 1)]

    # The phase: at each rising edge, when did the data last change?
    data_changes = []
    prev = None
    for i, v in enumerate(driven):
        if prev is None or v != prev:
            data_changes.append(out_cycles[i])
            prev = v
    stable = []
    for e in edges:
        prior = [c for c in data_changes if c <= e]
        if prior:
            stable.append(e - prior[-1])

    return {
        "bits": driven[:8],
        "data_period": data_period,
        "clock_periods": clock_periods[:4],
        "stable_before_edge": stable[:4],
        "out_cycles": out_cycles[:6],
        "edges": edges[:6],
    }


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        ROOT, "programs", "spi_pair.asm")
    asm = jas.Assembler()
    cwd = os.getcwd()
    os.chdir(os.path.dirname(path))
    try:
        with open(os.path.basename(path)) as fh:
            for line in fh:
                jas.assemble_line(asm, line, set())
    finally:
        os.chdir(cwd)
    jas.resolve_jumps(asm)

    m = measure(asm, "spi_data", "spi_clock")
    for k, v in m.items():
        print(f"{k:22s} {v}")
    print()
    target = [(0xA5 >> i) & 1 for i in range(8)]
    print(f"target LSB-first 0xA5: {target}")
    if m["bits"] == target:
        print("DATA: correct")
    else:
        print("DATA: WRONG")
    if m["data_period"] and m["clock_periods"]:
        same = all(p == m["data_period"] for p in m["clock_periods"])
        print(f"PERIODS: data={m['data_period']} clock={m['clock_periods']} "
              f"-> {'MATCH' if same else 'MISMATCH'}")
        if m["stable_before_edge"]:
            print(f"STABLE before each edge: {m['stable_before_edge']} cycles")


if __name__ == "__main__":
    main()
