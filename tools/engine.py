"""A cycle-accurate model of ONE pio engine, written from src/pio.sv.

WHY THIS EXISTS
    The cocotb test proves the chip performs the instructions. It does
    not prove that a PROTOCOL PROGRAM performs its protocol. The two
    are different claims, and the difference is where a bit-order bug
    hides: a UART program that shifts the wrong way still toggles the
    pin, still passes "two programs give two waveforms", and still
    speaks nothing a receiver can decode.

    So this model executes an assembled program in Python -- no
    simulator, no dependencies -- and the protocol tests in
    test/test_protocols.py decode what comes out. If the model and the
    RTL disagree, the model is wrong and the RTL is the authority; the
    model's job is to make the PROTOCOL claim testable.

THE SEMANTICS, FROM src/pio.sv
    delay != 0     : delay <= delay - 1; when delay == 1 the program
                     counter moves to pending_pc.  The side-set is HELD.
    delay == 0     : the instruction executes.  The side-set is captured
                     when the instruction has an auxiliary word and is
                     NOP (SIDE) or OUT.  pc <- next_pc; pending_pc <-
                     next_pc.  A WAIT that is not satisfied stays on the
                     same instruction.  A JMP that is taken moves pc and
                     pending_pc to the target.  If delay_cnt != 0 the
                     delay counter is loaded (so the hold is delay_cnt
                     cycles AFTER the execute cycle).

    SET  : osr <- aux_word[6:0]        (seven bits -- see the note below)
    OUT  : the OSR bit 0 is loaded into side_val[0] and the mask comes
           from the auxiliary word
    IN   : isr <- {31'd0, pin_val}, the sampled pin is pin_map when the
           pin field is 0
    PUSH : osr <- osr << 1
    POP  : osr <- osr >> 1

    The three behaviours that differ from docs/ARCHITECTURE.md are
    reproduced here EXACTLY as the RTL does them, because a model that
    performed the documented intent would hide the gap the protocol
    tests are there to find.  They are named in KNOWN_GAPS below.
"""

KNOWN_GAPS = (
    "OUT loads the OSR bit into side_val bit 0 only. A program that "
    "OUTs to a pin other than pin 0 drives that pin low for every bit.",
    "SET loads seven bits of the auxiliary word, not thirty-two.",
    "ISR is one bit: IN overwrites it with the sampled level, it does "
    "not shift.",
)

OP_NOP, OP_SET, OP_IN, OP_OUT = 0x00, 0x02, 0x04, 0x08
OP_PUSH, OP_POP, OP_WAIT, OP_JMP = 0x10, 0x20, 0x40, 0x80

PIN_COUNT = 14
WORDS = 64


class Engine:
    def __init__(self, words, pin_count=PIN_COUNT, pin_source=None):
        self.mem = [0] * WORDS
        for i, w in enumerate(words):
            self.mem[i] = w & 0xFFFFFFFF
        self.pin_count = pin_count
        self.pc = 0
        self.osr = 0
        self.isr = 0
        self.delay = 0
        self.pending_pc = 0
        self.pin_map = 0
        self.enabled = False
        self.side_mask = 0
        self.side_val = 0
        # External levels on the sampled pins. A pin that the engine
        # itself drives reads back its own driven level (the chip
        # feeds pin_out back into pin_in).
        self.external = pin_source or (lambda pin: 0)

    # ── the pin bus ────────────────────────────────────────────────
    def pin_out(self, pin):
        return (self.side_val >> pin) & 1

    def pin_oe(self, pin):
        return (self.side_mask >> pin) & 1

    def pin_level(self, pin):
        """pin_in (the level the engine samples)."""
        if self.pin_oe(pin):
            return self.pin_out(pin)
        if pin >= self.pin_count:
            return 0
        return self.external(pin) & 1

    def outputs(self):
        return {p: (self.pin_out(p) if self.pin_oe(p) else None)
                for p in range(self.pin_count)}

    # ── one clock ──────────────────────────────────────────────────
    def step(self):
        if not self.enabled:
            return
        if self.delay != 0:
            self.delay -= 1
            if self.delay == 0:
                self.pc = self.pending_pc
            return

        ir = self.mem[self.pc % WORDS]
        aux = self.mem[(self.pc + 1) % WORDS]
        op = (ir >> 24) & 0xFF
        delay_cnt = (ir >> 8) & 0xFFFF
        pin_idx = (ir >> 3) & 0x1F
        level = (ir >> 2) & 1
        cond = (ir >> 1) & 1
        has_aux = ir & 1

        if op == OP_JMP:
            side_mask, side_val_now = 0, 0
        else:
            side_mask = (aux >> 15) & 0x7FFF
            side_val_now = aux & 0x7FFF

        eff_pin = self.pin_map if (op == OP_IN and pin_idx == 0) else pin_idx
        pin_val = self.pin_level(eff_pin) if eff_pin < self.pin_count else 0
        wait_ok = pin_val == level
        jump = op == OP_JMP and (cond == 0 or wait_ok)

        next_osr, next_isr = self.osr, self.isr
        next_pc = self.pc + (2 if has_aux else 1)

        if op == OP_SET:
            next_osr = side_val_now & 0x7F
        elif op == OP_PUSH:
            next_osr = (self.osr << 1) & 0xFFFFFFFF
        elif op == OP_POP:
            next_osr = self.osr >> 1
        elif op == OP_OUT:
            next_osr = (self.osr << 1) & 0xFFFFFFFF
        elif op == OP_IN:
            next_isr = pin_val

        if op == OP_OUT:
            applied = self.osr & 1        # bit 0 only -- see KNOWN_GAPS
        else:
            applied = side_val_now

        if has_aux and op in (OP_NOP, OP_OUT):
            self.side_mask = side_mask
            self.side_val = applied

        self.osr = next_osr
        self.isr = next_isr
        self.pc = next_pc
        self.pending_pc = next_pc

        if op == OP_WAIT and not wait_ok:
            self.pc = self.pc     # stay
            self.pending_pc = self.pc
        if op == OP_JMP and jump:
            target = aux & ((1 << 6) - 1)
            self.pc = target
            self.pending_pc = target

        if delay_cnt != 0:
            self.delay = delay_cnt

    def run(self, cycles, on_cycle=None):
        for c in range(cycles):
            self.step()
            if on_cycle:
                on_cycle(c, self)


class EngineBank:
    """The engine BANK: several engines sharing one pin bus.

    This is the model of src/pio.sv's bank, and it exists because of
    the finding that a single engine cannot drive a protocol's data
    line and clock line at the same time:

      * OUT writes the level into side-set bit 0 ONLY, so OUT can put a
        data bit on pin 0 and on no other pin;
      * a SIDE-SET replaces the WHOLE side-set -- mask and value -- so
        naming a second pin drops the first one's mask.

    The RTL resolves that by ORing the engines' side-sets onto the
    shared bus (src/pio.sv):

        pin_out_int |= (side_val_rd[e] & side_mask_rd[e]);
        pin_oe_int  |= side_mask_rd[e];

    so engine 0 can drive the data line while engine 1 drives the
    clock line, and the chip carries both.  That is what the four
    engines are for.

    This class reproduces that combination, so a PAIRED program -- two
    halves in two engines -- can be tested the same way a single one
    can.
    """

    def __init__(self, programs, pin_count=PIN_COUNT, pin_source=None):
        """programs: a list of word-lists, one per engine."""
        self.engines = [Engine(w, pin_count=pin_count, pin_source=pin_source)
                        for w in programs]
        self.pin_count = pin_count
        self.external = pin_source or (lambda pin: 0)

    def _bus(self):
        """The shared pin bus: the engines' side-sets OR'd together."""
        out = 0
        oe = 0
        for e in self.engines:
            out |= (e.side_val & e.side_mask)
            oe |= e.side_mask
        return out, oe

    def pin_level(self, pin):
        """What a pin reads: its own driven level, else the outside."""
        out, oe = self._bus()
        if (oe >> pin) & 1:
            return (out >> pin) & 1
        if pin >= self.pin_count:
            return 0
        return self.external(pin) & 1

    def step(self):
        # Every engine sees the bus as it is at the START of the cycle,
        # and they all step together -- which is what the RTL does.
        levels = [self.pin_level(p) for p in range(self.pin_count)]
        for e in self.engines:
            e.external = lambda pin, _lv=levels: _lv[pin]
            e.step()

    def run(self, cycles, on_cycle=None):
        for c in range(cycles):
            self.step()
            if on_cycle:
                on_cycle(c, self)


def assemble(words_source):
    """Assemble text (or a file) with the tape-out's own assembler."""
    import os
    import sys
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import jas

    asm = jas.Assembler()
    for line in words_source.splitlines():
        jas.assemble_line(asm, line, set())
    jas.resolve_jumps(asm)
    return [asm.words[i] for i in sorted(asm.words)]
