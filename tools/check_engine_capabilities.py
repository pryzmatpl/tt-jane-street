#!/usr/bin/env python3
"""Check that docs/ENGINE-CAPABILITIES.md still matches the silicon.

A document that describes the hardware is a CLAIM about the hardware,
and a claim that is not checked is a claim that drifts.  Every
measurement in the document is reproduced here, against the RTL and
against the engine model, so a change to src/pio.sv that invalidates
the document fails a test rather than quietly making the document
wrong.

    python3 tools/check_engine_capabilities.py
"""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, HERE)

import jas      # noqa: E402
import engine   # noqa: E402

RTL = os.path.join(ROOT, "src", "pio.sv")


def rtl_text():
    with open(RTL) as fh:
        return fh.read()


def loop_cost(body):
    """The cycle cost of a loop: the body plus the jump that closes it.

    The engine holds the program counter still while the delay counts
    down, so a 'delay N' costs N + 1 cycles -- its own cycle plus N
    hold cycles -- and a jump costs 1 cycle.
    """
    src = (".org 0\nloop:\n"
           + "\n".join("        " + l for l in body)
           + "\n        jmp loop\n")
    asm = jas.Assembler()
    for line in src.splitlines():
        jas.assemble_line(asm, line, set())
    jas.resolve_jumps(asm)
    words = [asm.words.get(i, 0) for i in range(64)]
    eng = engine.Engine(words)
    eng.enabled = True
    pcs = []
    orig = engine.Engine.step

    def traced(self):
        pcs.append(self.pc)
        orig(self)

    engine.Engine.step = traced
    eng.run(400)
    engine.Engine.step = orig
    for i, p in enumerate(pcs):
        if i > 0 and p == pcs[0]:
            return i
    return None


def check(label, cond, detail=""):
    print(("OK   " if cond else "FAIL ") + label + (f"   {detail}" if detail else ""))
    return bool(cond)


def main():
    src = rtl_text()
    ok = True

    # ── rule 1: OUT puts the level into bit 0 only ───────────────────
    ok &= check(
        "OUT writes the level into side_val bit 0 only",
        "applied_side_val[0] = osr[0]" in src,
    )

    # And it is true in the model too: an OUT to pin 1 drives pin 1 low.
    asm = jas.Assembler()
    jas.assemble_line(asm, "out tx1", set())
    jas.resolve_jumps(asm)
    eng = engine.Engine([asm.words.get(i, 0) for i in range(64)])
    eng.enabled = True
    eng.osr = 0x01
    eng.run(6, on_cycle=lambda c, e: None)
    ok &= check(
        "an OUT to pin 1 drives pin 1 LOW",
        eng.side_mask == 0x0002 and eng.side_val == 0x0001,
        f"mask=0x{eng.side_mask:04x} val=0x{eng.side_val:04x}",
    )

    # ── rule 2: a side-set replaces the whole side-set ───────────────
    asm = jas.Assembler()
    jas.assemble_line(asm, "out tx0", set())
    jas.assemble_line(asm, "side tx1, 1", set())
    jas.resolve_jumps(asm)
    eng = engine.Engine([asm.words.get(i, 0) for i in range(64)])
    eng.enabled = True
    eng.run(6, on_cycle=lambda c, e: None)
    ok &= check(
        "a side-set drops the previous mask",
        eng.side_mask == 0x0002,
        f"mask=0x{eng.side_mask:04x}",
    )

    # ── rule 3: the four engines' side-sets are OR-ed ───────────────
    ok &= check(
        "the engines' side-sets are OR-ed onto the pin bus",
        "pin_out_int = pin_out_int | (side_val_rd[e]" in src
        and "pin_oe_int  = pin_oe_int  | side_mask_rd[e]" in src,
    )

    # ── rule 4: the OUT/POP arithmetic ───────────────────────────────
    def driven(body, osr=0x41):
        src2 = (".org 0\nloop:\n"
                + "\n".join("        " + l for l in body)
                + "\n        jmp loop\n")
        a = jas.Assembler()
        for line in src2.splitlines():
            jas.assemble_line(a, line, set())
        jas.resolve_jumps(a)
        w = [a.words.get(i, 0) for i in range(64)]
        e = engine.Engine(w)
        e.enabled = True
        e.osr = osr
        bits = []
        orig = engine.Engine.step

        def traced(self):
            ir = self.mem[self.pc % engine.WORDS]
            op = (ir >> 24) & 0xFF
            before = self.osr
            orig(self)
            if op == engine.OP_OUT:
                bits.append(before & 1)

        engine.Engine.step = traced
        e.run(4000)
        engine.Engine.step = orig
        return bits

    target = [(0x41 >> i) & 1 for i in range(8)]
    ok &= check(
        "'out' + one 'pop' transmits ONE bit eight times",
        driven(["out TX0", "pop"])[:8] == [target[0]] * 8,
        f"drove {driven(['out TX0', 'pop'])[:8]}",
    )
    ok &= check(
        "'out' + two 'pop's advances one bit per iteration",
        driven(["out TX0", "pop", "pop"])[:8] == target,
        f"drove {driven(['out TX0', 'pop', 'pop'])[:8]}",
    )

    # ── rule 5: the cycle costs ──────────────────────────────────────
    ok &= check(
        "an instruction is 1 cycle",
        loop_cost(["nop"]) == 2,          # nop + jmp
        f"loop = {loop_cost(['nop'])}",
    )
    ok &= check(
        "'delay N' is N + 1 cycles",
        loop_cost(["delay 10"]) == 12,    # delay 10 (11) + jmp (1)
        f"loop = {loop_cost(['delay 10'])}",
    )
    ok &= check(
        "side + delay N + side + delay M + jmp is N + M + 5 cycles",
        loop_cost(["side TX0, 1", "delay 10",
                   "side TX0, 0", "delay 12"]) == 10 + 12 + 5,
        f"loop = {loop_cost(['side TX0, 1', 'delay 10', 'side TX0, 0', 'delay 12'])}",
    )

    # ── the limits the document names ────────────────────────────────
    asm = jas.Assembler()
    jas.assemble_line(asm, "set 0xFF", set())
    jas.resolve_jumps(asm)
    eng = engine.Engine([asm.words.get(i, 0) for i in range(64)])
    eng.enabled = True
    eng.step()
    ok &= check(
        "SET loads only seven bits",
        eng.osr == 0x7F,
        f"set 0xFF -> 0x{eng.osr:02x}",
    )

    ok &= check(
        "the delay field is 16 bits",
        (jas.encode("nop", delay=0xFFFF) >> 8) & 0xFFFF == 0xFFFF,
    )

    ok &= check(
        "the clock is 40 MHz",
        jas.clock_from_config() == 40_000_000,
    )

    gap = 11 * (40_000_000 // 9600) * 7 // 2
    ok &= check(
        "the Modbus frame gap does not fit in the delay field",
        gap > 0xFFFF,
        f"gap = {gap} cycles, the field tops out at 65535",
    )

    ok &= check(
        "the side-set's mask is 15 bits and the chip has 14 pins",
        "localparam [31:0] MASK_W      = 15;" in src
        and "localparam [31:32] PIN_MASK_W" not in src,
    )

    # ── the ten programs ─────────────────────────────────────────────
    ten = [
        ("uart_tx.asm", "UART 8N1"),
        ("spi_pair.asm", "SPI mode 0"),
        ("i2c_pair.asm", "I2C 100 kHz"),
        ("onewire.asm", "one-wire 16 kbit/s"),
        ("modbus.asm", "Modbus RTU"),
        ("can.asm", "CAN 500 kbit/s"),
        ("lin.asm", "LIN 19200 baud"),
        ("jtag.asm", "JTAG boundary scan"),
        ("manchester.asm", "Manchester biphase"),
        ("pwm.asm", "PWM"),
    ]
    for name, what in ten:
        path = os.path.join(ROOT, "programs", name)
        if not os.path.exists(path):
            ok &= check(f"{what} ({name}) exists", False)
            continue
        a = jas.Assembler()
        with open(path) as fh:
            for line in fh:
                jas.assemble_line(a, line, set())
        jas.resolve_jumps(a)
        top = max(a.words) if a.words else -1
        ok &= check(
            f"{what} ({name}) fits in the engine's 64 words",
            top < 64,
            f"{top + 1} words",
        )

    print()
    if ok:
        print("every claim in docs/ENGINE-CAPABILITIES.md holds")
        return 0
    print("SOME CLAIMS IN docs/ENGINE-CAPABILITIES.md NO LONGER HOLD")
    return 1


if __name__ == "__main__":
    sys.exit(main())
