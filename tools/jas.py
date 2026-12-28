#!/usr/bin/env python3
"""jas - the Jane Street protocol emulator assembler.

WHAT THIS IS
    An assembler for the protocol engine's instruction word. The protocol
    of a serial bus is a program in this language, and the program is
    loaded into the chip's instruction memory after fabrication. That is
    the whole point of the chip: the protocol is in the program, not in
    the silicon.

THE INSTRUCTION WORD
    A 32-bit word. The opcode is one-hot in bits [31:24]. The operands
    live in the low bits:

        [23:8]   DELAY   the cycle count to wait after this instruction
        [7:3]    PIN     the pin index for a pin operation
        [2]      LEVEL   the level a WAIT waits for
        [1]      COND    the jump is conditional on the pin
        [0]      AUX     the next slot is an auxiliary word

    A jump's target is NOT in the instruction word. It is in the
    auxiliary word, because the program counter is six bits wide and
    the instruction word has no room for it:

        [5:0]    TARGET  the instruction index to jump to

    (This header used to describe an older format -- a 26-bit opcode
    field, a 12-bit delay, and the jump target inside the instruction
    word. The code below has always used the layout above; the header
    was the part that was out of date. The RTL in src/pio.sv is the
    authority: `op = ir[31:24]`, `delay_cnt = ir[23:8]`,
    `pin_idx = ir[7:3]`, `level = ir[2]`, `cond = ir[1]`,
    `has_aux = ir[0]`, and `target = aux_word[PC_W-1:0]`.)

THE SIDE-SET IS A SEPARATE WORD
    Which pins the engine drives, and to what level, is NOT in the
    instruction word. It is a second word, fetched at the next slot.

    That is because the side-set mask needs one bit per pin. With 14
    protocol pins the mask is 15 bits, and the side-set value is one
    bit per pin in the low bits of its own word. Putting both in the
    instruction word would not fit alongside a 16-bit delay.

    So a side-setting instruction occupies TWO slots: the instruction,
    then the side-set word. The assembler lays them out and the program
    counter skips the side-set word automatically.

    The 16-bit delay reaches 65535 cycles. At 60 MHz that is 1094 us,
    which covers every baud rate a serial protocol uses.

THE PIN MAP
    14 protocol pins, numbered the way the chip numbers them:

        0..3    the bidirectional protocol bus (drive and sample)
        4..7    the sampled-only protocol inputs
        8..13   the driven-only protocol outputs

    The names below are aliases for those numbers.

OUTPUT
    A hex file, one 32-bit word per line, in instruction order. That is
    exactly the order the chip's instruction memory holds, so the file
    can be written straight into the engine's memory window.

EXAMPLES
    Write a UART transmitter that sends the byte in the OSR at 9600 baud
    on pin 0, with the bit period in cycles:

        .equ uart_bit_period, 6250
        .include uart.asm
        .org 0
        set 0x55
        jmp uart_tx_byte
"""

import argparse
import json
import os
import re
import sys

# ── the clock, read from the chip's own configuration ────────────────────
#
# The chip's clock period lives in src/config.json as CLOCK_PERIOD, in
# nanoseconds. That is the period the flow times the design against, so
# it is the period a program's cycle counts have to be computed against.
#
# Reading it here means there is ONE number, in ONE place. Before this,
# the clock period was in src/config.json and the bit periods were
# separate literals in six program files, and when the clock moved from
# 17 ns to 25 ns only one of them was updated.
#
# The fallback is the measured 25 ns period, and it is a fallback rather
# than the default because a hard-coded fallback is exactly the kind of
# second source of truth this exists to remove. If src/config.json is
# missing or has no CLOCK_PERIOD, the assembler says so and stops.

_DEFAULT_CLOCK_PERIOD_NS = 25.0


def clock_from_config():
    """The chip's clock frequency in Hz, read from src/config.json.

    src/config.json is JSON with a "//"-prefixed comment convention: the
    keys that start with "//" are documentation and are ignored here.
    """
    here = os.path.dirname(os.path.abspath(__file__))
    config_path = os.path.join(here, "..", "src", "config.json")
    period_ns = None
    try:
        with open(config_path) as f:
            config = json.load(f)
        for key, value in config.items():
            if key.startswith("//"):
                continue
            if key == "CLOCK_PERIOD":
                period_ns = float(value)
                break
    except (OSError, ValueError) as exc:
        raise SystemExit(
            f"jas: cannot read the chip's clock from {config_path}: {exc}\n"
            f"     Pass --clock-hz explicitly.")

    if period_ns is None:
        raise SystemExit(
            f"jas: {config_path} has no CLOCK_PERIOD.\n"
            f"     Pass --clock-hz explicitly.")

    return int(round(1e9 / period_ns))

# ── the pin aliases ──────────────────────────────────────────────────────

PINS = {
    # 0..3   the bidirectional protocol bus (drive and sample)
    "tx0": 0, "tx1": 1, "tx2": 2, "tx3": 3,
    # 4..7   the sampled-only protocol inputs
    "rx0": 4, "rx1": 5, "rx2": 6, "rx3": 7,
    # 8..13  the driven-only protocol outputs
    "out0": 8, "out1": 9, "out2": 10, "out3": 11, "out4": 12, "out5": 13,
}

# The protocol-specific names. These are aliases for the pins above, so
# a program can say CS_N instead of TX2 and still mean the same pin.
#
# THE DATA LINE IS ALWAYS PIN 0, AND THAT IS NOT A CHOICE
#
# The engine's OUT sets the side-set's MASK from its auxiliary word, but
# writes the LEVEL into side-set bit 0 only -- src/pio.sv:
#
#     if (op == OP_OUT) begin
#         applied_side_val = '0;
#         applied_side_val[0] = osr[0];
#     end
#
# So OUT can put a data bit on PIN 0 and on no other pin: with the mask
# on pin 1 the level lands in bit 0, and pin 1 is driven LOW for every
# data bit.  The SIDE-SET, whose value comes from the auxiliary word,
# CAN name any pin -- but only a LITERAL level, not the OSR.
#
# So every protocol program puts its DATA line on TX0 (pin 0) and its
# CLOCK on TX1 (pin 1), where the side-set can drive it to a literal.
# The chip's pin map is deliberately flat, so this is the program's
# choice -- but it is the same choice every time, because it is the
# only one that works.
#
#   SPI:  MOSI on TX0, SCLK on TX1, MISO on RX0, CS_N on TX2
#   I2C:  SDA on TX0, SCL on TX1, SDA_IN on RX0
#   1-WIRE: ONEWIRE on TX0 (it is both the data line and the clock)

ALIASES = {
    # SPI
    "mosi": "tx0",
    "sclk": "tx1",
    "miso": "rx0",
    "cs_n": "tx2",
    # I2C
    "sda": "tx0",
    "scl": "tx1",
    "sda_in": "rx0",
    # one-wire: a single bidirectional line
    "onewire": "tx0",
    "one_wire": "tx0",
    # a UART's line is the data line
    "uart_tx": "tx0",
    "uart_rx": "rx0",
    # Modbus RS-485
    "rs485_tx": "tx0",
    "rs485_rx": "rx0",
    # CAN: the single wire
    "can_h": "tx0",
    "can_l": "tx1",
    # THE FIFTEENTH PIN -- the release.
    #
    # The side-set's mask is 15 bits wide and the chip has 14 pins, so
    # mask bit 14 is DROPPED by the RTL (src/pio.sv: PIN_MASK_W is
    # min(MASK_W, PIN_W) = 14).  Naming pin 14 therefore sets a mask bit
    # that drives nothing -- which is exactly how a program RELEASES an
    # open-drain bus.
    #
    # This matters for I2C and one-wire, where a '1' means "let the
    # pull-up bring the line high" and the program must be able to say
    # "do not drive this pin".
    "release": "14",
    "none": "14",
}

# ── the opcodes ──────────────────────────────────────────────────────────
#
# One-hot in bits [31:26].

OPCODES = {
    "nop": 0,
    "set": 1,
    "in": 2,
    "out": 3,
    "push": 4,
    "pop": 5,
    "wait": 6,
    "jmp": 7,
}

# The opcode is ONE-HOT in bits [31:24].
#
# One-hot rather than binary because the decoder is then a set of
# comparisons against literals instead of a priority encoder, which is
# shallower and cheaper in gates.
#
# NOP is the exception: it is the ALL-ZERO word, not one-hot. That is
# deliberate. An instruction memory that has been reset, or that has
# never been written, holds NOP, and an all-zero word is the one thing
# that can be relied on to mean "do nothing" with no decoding logic at
# all. The decoder treats a zero opcode as NOP by falling through.
ONE_HOT_OPCODES = {k: v for k, v in OPCODES.items() if k != "nop"}

# The opcode field's width in the instruction word.
#
# EIGHT bits, one-hot. That leaves room for seven opcodes plus NOP,
# and the side-set does NOT need an eighth: a NOP with the AUX bit
# set IS the side-set instruction. JMP is the only other instruction
# that uses the auxiliary word, and JMP has its own opcode, so there
# is no ambiguity.
OPCODE_BITS = 8
OPCODE_SHIFT = 24


def opcode_word(name):
    """The one-hot opcode field for an operation."""
    if name == "nop":
        return 0
    return 1 << OPCODES[name]


def encode(op, delay=0, level=0, pin=0, cond=0, aux=False):
    """Pack one instruction word.

    The instruction word is:

        [31:24]  OPCODE    one-hot
        [23:8]   DELAY     16 bits -> 65535 cycles
        [7:3]    PIN       5 bits
        [2]      LEVEL     1 bit
        [1]      COND      1 bit
        [0]      AUX       the next slot is an auxiliary word
    """
    if not 0 <= delay <= 0xFFFF:
        raise ValueError(f"delay {delay} does not fit in 16 bits")
    if not 0 <= pin <= 0x1F:
        raise ValueError(f"pin {pin} does not fit in 5 bits")

    word = opcode_word(op) << OPCODE_SHIFT
    word |= (delay & 0xFFFF) << 8
    word |= (pin & 0x1F) << 3
    word |= (level & 0x1) << 2
    word |= (cond & 0x1) << 1
    word |= (1 if aux else 0)
    return word & 0xFFFFFFFF


def encode_aux(mask, value):
    """Pack an auxiliary word: the side-set mask and value.

        [29:15]  SIDE_MASK   which pins the side-set applies to
        [14:0]   SIDE_VALUE  the level of each of those pins
    """
    if not 0 <= mask <= 0x7FFF:
        raise ValueError(f"side mask {mask:#x} does not fit in 15 bits")
    word = (mask & 0x7FFF) << 15
    word |= value & 0x7FFF
    return word & 0xFFFFFFFF


def encode_target(target):
    """Pack a jump's auxiliary word: the target instruction index.

    The target is the engine's program counter width, which is six bits
    for a 64-word instruction memory.
    """
    if not 0 <= target <= 0x3F:
        raise ValueError(f"jump target {target} does not fit in 6 bits "
                         f"(the instruction memory is 64 words)")
    return target & 0x3F


def parse_pin(tok):
    """A pin token: a number, an alias name, or a protocol name."""
    tok = tok.strip()
    key = tok.lower()
    if key in ALIASES:
        key = ALIASES[key]
    if key in PINS:
        return PINS[key]
    if key.startswith("pin"):
        key = key[3:]
    try:
        return int(key, 0)
    except ValueError:
        raise ValueError(f"unknown pin '{tok}'")


def parse_mask(toks, asm=None):
    """A side-set mask: a pin list, or a number."""
    if len(toks) == 1:
        try:
            if asm is not None:
                return asm.value(toks[0])
            return int(toks[0], 0)
        except ValueError:
            pass
    mask = 0
    for t in toks:
        mask |= 1 << parse_pin(t)
    return mask


class Assembler:
    def __init__(self, clock_hz=None):
        self.words = {}       # address -> word
        self.labels = {}      # name -> address
        self.symbols = {}     # name -> constant value
        self.next_addr = 0

        # CLOCK_HZ is a BUILT-IN symbol, so a program can derive its bit
        # periods instead of hard-coding them:
        #
        #     .equ uart_bit_period, CLOCK_HZ / 9600
        #
        # It lives on the Assembler, not only in main(), so that anything
        # embedding the assembler -- a test, a host tool -- gets the same
        # clock the command line does. Its default is read from the chip's
        # OWN src/config.json, so the assembler and the silicon cannot
        # drift apart.
        #
        # That drift is not hypothetical. The clock moved from 17 ns to
        # 25 ns when the design was re-timed to close the slow corner,
        # and every hard-coded bit period in programs/ became two thirds
        # of the rate it claimed: UART 9600 became 6400 baud, and I2C
        # 100 kHz became 66.7 kHz -- below the I2C fast-mode floor, and
        # below the rate the competition's FAQ names as a target.
        if clock_hz is None:
            clock_hz = clock_from_config()
        self.clock_hz = clock_hz
        self.symbols["CLOCK_HZ"] = clock_hz

    def emit(self, word):
        if isinstance(word, tuple):
            # A jump placeholder: the label is not resolved yet.
            self.words[self.next_addr] = word
        else:
            self.words[self.next_addr] = word & 0xFFFFFFFF
        self.next_addr += 1
        return self.next_addr - 1

    def label(self, name):
        self.labels[name] = self.next_addr

    def resolve(self, name):
        if name in self.labels:
            return self.labels[name]
        raise ValueError(f"undefined label '{name}'")

    def value(self, tok):
        """A numeric token: a literal, or a named constant.

        An EXPRESSION is also accepted, because a program's numbers
        have to be derivable from each other and not only from .equ.
        The delay argument is the case that matters: a program that
        wants "the rest of the period" has to be able to say
        "delay pwm_period - pwm_high" and not have to define a third
        constant to hold it.

        (The expression evaluator is used only when the token is not a
        plain symbol or literal, so the common path is unchanged.)
        """
        tok = tok.strip()
        if tok in self.symbols:
            return self.symbols[tok]
        try:
            return int(tok, 0)
        except ValueError:
            pass
        if any(op in tok for op in "+-*/"):
            return self.eval_expr(tok)
        raise ValueError(f"unknown symbol '{tok}'")

    # ── the expression evaluator ────────────────────────────────────────
    #
    # Used by .equ so a bit period can be DERIVED from the clock rather
    # than written down. The grammar is:
    #
    #     expr    := term (('+' | '-') term)*
    #     term    := factor (('*' | '/') factor)*
    #     factor  := '(' expr ')' | symbol | integer
    #
    # Integer arithmetic only, and / is floor division. There is no
    # floating point anywhere in this file, on purpose: the delay is a
    # cycle count in the silicon and a fractional cycle is not a thing.

    def eval_expr(self, text):
        # The token pattern has to accept a symbol NAME, which may contain
        # letters and underscores -- CLOCK_HZ, uart_bit_period. So the
        # name pattern is a word of [A-Za-z_][A-Za-z0-9_]*, and a number
        # is handled separately by value() (which accepts 0x hex).
        tokens = re.findall(
            r"\(|\)|\+|-|\*|/|[A-Za-z_][A-Za-z0-9_]*|0[xX][0-9A-Fa-f]+|0[bB][01]+|[0-9]+",
            text,
        )
        if not tokens:
            raise ValueError("empty expression")
        pos = [0]

        def peek():
            return tokens[pos[0]] if pos[0] < len(tokens) else None

        def take():
            tok = peek()
            if tok is None:
                raise ValueError(f"unexpected end of expression in '{text}'")
            pos[0] += 1
            return tok

        def factor():
            tok = take()
            if tok == "(":
                val = expr()
                if peek() != ")":
                    raise ValueError(f"missing ')' in '{text}'")
                take()
                return val
            if tok in "+-":
                val = factor()
                return -val if tok == "-" else val
            return self.value(tok)

        def term():
            val = factor()
            while peek() in ("*", "/"):
                op = take()
                rhs = factor()
                if op == "*":
                    val = val * rhs
                else:
                    if rhs == 0:
                        raise ValueError(f"division by zero in '{text}'")
                    val = val // rhs
            return val

        def expr():
            val = term()
            while peek() in ("+", "-"):
                op = take()
                rhs = term()
                val = val + rhs if op == "+" else val - rhs
            return val

        result = expr()
        if pos[0] != len(tokens):
            raise ValueError(f"trailing junk in expression '{text}'")
        return result


# ── the directives ───────────────────────────────────────────────────────

def do_org(asm, rest):
    addr = asm.value(rest.strip())
    asm.next_addr = addr


def do_equ(asm, rest):
    # .equ NAME, VALUE
    parts = [p.strip() for p in rest.split(",", 1)]
    if len(parts) != 2:
        raise ValueError(".equ needs a name and a value")
    asm.symbols[parts[0]] = asm.value(parts[1])


def do_equ(asm, rest):
    # .equ NAME, VALUE
    #
    # VALUE may be an EXPRESSION over the symbol table, so a program can
    # derive a bit period from the clock instead of hard-coding it.
    #
    # THE REASON. The chip's clock period moved from 17 ns to 25 ns
    # (60 MHz to 40 MHz) when the design was re-timed to close the slow
    # corner. Every protocol program carried its bit period as a LITERAL
    # number of cycles, computed for 60 MHz. At 40 MHz the same literal
    # gives exactly 2/3 of the intended rate -- UART 9600 became 6400,
    # I2C 100 kHz became 66.7 kHz, which is below the I2C fast-mode
    # floor. The literals were the bug: a number that has to be changed
    # by hand when the clock changes, and that nobody changed.
    #
    # So the clock is now a symbol, and the bit periods are expressions
    # over it:
    #
    #     .equ CLOCK_HZ, 40000000
    #     .equ uart_bit_period, CLOCK_HZ / 9600
    #
    # and the assembler's default CLOCK_HZ is read from the chip's own
    # src/config.json, so the two cannot drift apart.
    #
    # The expression language is deliberately small: + - * / and
    # parentheses over integer symbols and literals. There is no
    # precedence table beyond the usual one, and no functions.
    parts = [p.strip() for p in rest.split(",", 1)]
    if len(parts) != 2:
        raise ValueError(".equ needs a name and a value")
    asm.symbols[parts[0]] = asm.eval_expr(parts[1])


def do_include(asm, rest, includes):
    # .include FILE
    #
    # THE HOST'S .equ OVERRIDES THE INCLUDED FILE'S.
    #
    # uart.asm documents this:
    #
    #     .equ uart_bit_period, 6250
    #     .include uart.asm
    #
    # and says "the host overrides them with its own .equ before the
    # .include, so a program can pick any baud rate".
    #
    # It did not work, because the .equ inside uart.asm was processed
    # AFTER the host's and simply overwrote it. The delay in the
    # assembled program was 6250 -- the 9600 baud value -- whatever
    # the host asked for. A program that asked for 115200 baud got
    # 9600, silently, and the only symptom was a waveform ten times
    # too slow.
    #
    # So the included file's .equ is IGNORED when the symbol is
    # already defined. That is the whole of the override mechanism:
    # the host defines it first, and the include cannot take it back.
    #
    # The symbols the include sets are still recorded, so the include
    # works on its own -- uart.asm assembles with its own defaults
    # when it is included with nothing before it.
    path = rest.strip()
    if path in includes:
        raise ValueError(f"recursive include of '{path}'")
    includes.add(path)
    with open(path) as f:
        for line in f:
            before = dict(asm.symbols)
            assemble_line(asm, line, includes)
            # Any symbol the included file just changed, and that the
            # host had already defined, goes back to the host's value.
            for name, value in before.items():
                if asm.symbols.get(name) != value:
                    asm.symbols[name] = value


def do_label(asm, rest):
    asm.label(rest.strip().rstrip(":"))


def do_word(asm, rest):
    for tok in rest.split(","):
        asm.emit(asm.value(tok))


def do_reserve(asm, rest):
    n = asm.value(rest.strip())
    for _ in range(n):
        asm.emit(0)


# ── the instructions ─────────────────────────────────────────────────────

def do_set(asm, rest):
    # set <value>
    #
    # The value goes in the auxiliary word, because the instruction word
    # has no room for a value field alongside a 16-bit delay.
    value = asm.value(rest.strip().split(",")[0])
    asm.emit(encode("set", aux=True))
    asm.emit(value & 0x7F)


def do_in(asm, rest):
    # in [pin]
    #
    # With no argument, the engine samples the pin named by its own
    # PIN_MAP register -- which is how a program that changes pin at
    # run time works. With a pin argument, the instruction names the
    # pin directly.
    tok = rest.strip()
    if tok:
        pin = parse_pin(tok)
    else:
        pin = 0    # the PIN_MAP register's value is used at run time
    asm.emit(encode("in", pin=pin))


def do_out(asm, rest):
    # out [pins]
    #
    # OUT drives the masked pins to the OSR's bit 0 and then shifts the
    # OSR left. The pins come from the auxiliary word's mask; the
    # VALUE is ignored, because the OSR supplies the level.
    #
    # With no argument, the mask is pin 0 -- which is where a UART
    # line lives.
    tok = rest.strip()
    if tok:
        pins = [parse_pin(t) for t in tok.split()]
    else:
        pins = [0]
    mask = 0
    for p in pins:
        mask |= 1 << p
    asm.emit(encode("out", aux=True))
    asm.emit(encode_aux(mask, 0))


def do_push(asm, rest):
    asm.emit(encode("push"))


def do_pop(asm, rest):
    asm.emit(encode("pop"))


def do_wait(asm, rest):
    # wait pin, level
    parts = [p.strip() for p in rest.split(",")]
    pin = parse_pin(parts[0])
    level = 0
    if len(parts) > 1:
        level = 1 if parts[1].lower() in ("1", "high", "hi") else 0
    asm.emit(encode("wait", pin=pin, level=level))


def do_jmp(asm, rest):
    # jmp label | jmp label, pin, level
    #
    # A jump's target goes in the auxiliary word, so this emits TWO
    # words: the instruction, then the target.
    parts = [p.strip() for p in rest.split(",")]
    target_tok = parts[0]
    pin, level, cond = 0, 0, 0
    if len(parts) > 1:
        pin = parse_pin(parts[1])
        cond = 1
        if len(parts) > 2:
            level = 1 if parts[2].lower() in ("1", "high", "hi") else 0
    if target_tok.startswith("."):
        # A local label, resolved by the caller.
        asm.emit(("local", target_tok, pin, level, cond))
    else:
        asm.emit(("label", target_tok, pin, level, cond))


def do_side(asm, rest):
    # side <pins> [, <value>]
    #
    # This emits TWO words: the instruction, then the auxiliary word.
    # The instruction carries the AUX flag; the auxiliary word carries
    # the side-set mask and the side-set value.
    #
    # The engine's program counter skips the auxiliary word, so the
    # program never has to think about it.
    parts = [p.strip() for p in rest.split(",")]
    pin_toks = parts[0].split()
    pins = [parse_pin(t) for t in pin_toks]
    mask = 0
    value_bits = 0
    for p in pins:
        mask |= 1 << p
    value = 1
    if len(parts) > 1 and parts[1]:
        value = asm.value(parts[1])
    for p in pins:
        if value:
            value_bits |= 1 << p

    # A NOP with the AUX bit set is the side-set instruction. JMP is
    # the only other instruction that uses the auxiliary word, and it
    # has its own opcode, so there is no ambiguity.
    asm.emit(encode("nop", aux=True))
    asm.emit(encode_aux(mask, value_bits))


def do_delay(asm, rest):
    # delay <count>
    asm.emit(encode("nop", delay=asm.value(rest.strip())))


def do_nop(asm, rest):
    # nop
    #
    # ONE CYCLE OF NOTHING, and it has to be expressible.
    #
    # A program that needs to burn a cycle used to have no way to say
    # so, because "nop" was not a mnemonic: the dispatcher fell
    # through to "a bare label on its own line" and turned the word
    # into a LABEL CALLED "nop".  The program assembled, every label
    # resolved, nothing failed -- and the instruction simply was not
    # there.  A paired program that needs its two halves to have the
    # same instruction count needs a real one-cycle no-op, and the
    # silent-label behaviour made it impossible to write.
    #
    # This is the all-zero instruction: the same word an engine that
    # has been reset holds.
    asm.emit(encode("nop"))


# ── the line dispatcher ─────────────────────────────────────────────────

SIMPLE = {
    "set": do_set, "in": do_in, "out": do_out,
    "push": do_push, "pop": do_pop, "wait": do_wait,
}


def assemble_line(asm, line, includes):
    line = line.split(";")[0].split("//")[0].strip()
    if not line:
        return

    parts = line.split(None, 1)
    raw = parts[0]
    mnemonic = raw.lower()
    rest = parts[1] if len(parts) > 1 else ""

    # A LABEL
    #
    # "name:" is a label. "name" on its own line is also a label, but
    # only if the rest of the line is empty -- otherwise it is an
    # instruction whose name happens to not be a mnemonic.
    if raw.endswith(":"):
        asm.label(raw[:-1])
        # A label can share its line with an instruction:
        #
        #     loop:   side TX0, 0
        #
        # The first version of this returned here and dropped the
        # instruction. programs/demo.asm is written that way, so the
        # example's first side-set was silently missing from the
        # assembled program -- the demo drove the pin high from reset
        # and never produced its low phase. Nothing failed: the label
        # was defined, the program assembled, and the waveform was
        # merely wrong.
        if not rest.strip():
            return
        line = rest
        parts = line.split(None, 1)
        raw = parts[0]
        mnemonic = raw.lower()
        rest = parts[1] if len(parts) > 1 else ""

    if mnemonic == ".org":
        do_org(asm, rest)
    elif mnemonic in (".equ", ".set"):
        do_equ(asm, rest)
    elif mnemonic == ".include":
        do_include(asm, rest, includes)
    elif mnemonic == ".word":
        do_word(asm, rest)
    elif mnemonic == ".reserve":
        do_reserve(asm, rest)
    elif mnemonic == ".label":
        do_label(asm, rest)
    elif mnemonic in SIMPLE:
        SIMPLE[mnemonic](asm, rest)
    elif mnemonic == "jmp":
        do_jmp(asm, rest)
    elif mnemonic == "side":
        do_side(asm, rest)
    elif mnemonic == "delay":
        do_delay(asm, rest)
    elif mnemonic == "nop":
        do_nop(asm, rest)
    elif mnemonic.startswith("."):
        pass    # an unknown directive is ignored
    else:
        # A bare label on its own line, with nothing after it.
        asm.label(raw)


def resolve_jumps(asm):
    """Patch the placeholder jump words now that every label is known.

    A jump is two words: the instruction, then the auxiliary word that
    carries the target. The placeholder sits in the instruction's slot
    and the target word is inserted right after it.

    The insertion SHIFTS every later instruction up by one, so the
    labels have to move with their code. That means the targets have
    to be computed against the FINAL layout.

    The layout is computed ANALYTICALLY instead, in one pass:

      1. Count the jumps. Each jump occupies two slots, so the final
         address of any original address a is a plus the number of
         jumps that come BEFORE it. That gives the final layout
         without mutating anything.
      2. Resolve the labels against that final layout.
      3. Lay the words out.
    """
    # ── pass 1: the final address of every original address ──────
    #
    # A jump at original address j occupies two final slots, so every
    # original address after j shifts up by one.
    jump_addrs = sorted(a for a, w in asm.words.items()
                         if isinstance(w, tuple))

    def final_addr(a):
        """The final address of an original address."""
        shift = 0
        for j in jump_addrs:
            if a > j:
                shift += 1
        return a + shift

    # ── pass 2: the final address of every label ─────────────────
    final_labels = {name: final_addr(addr)
                    for name, addr in asm.labels.items()}

    # ── pass 3: lay the words out ────────────────────────────────
    new_words = {}
    for a, w in asm.words.items():
        fa = final_addr(a)
        if isinstance(w, tuple):
            kind, name, pin, level, cond = w
            if kind != "label":
                raise ValueError(
                    f"local label '{name}' is not supported here")
            new_words[fa] = encode("jmp", pin=pin, level=level, cond=cond,
                                   aux=True)
            # The auxiliary word with the target goes in the next slot.
            if name not in final_labels:
                raise ValueError(f"undefined label '{name}'")
            new_words[fa + 1] = encode_target(final_labels[name])
        else:
            new_words[fa] = w

    asm.words = new_words
    asm.labels = final_labels


def shift_words_after(asm, addr, inserts):
    """Insert words at the given addresses, shifting the rest up.

    `inserts` maps an address to the word to put there. Everything at or
    after the insertion points moves up to make room.
    """
    if not inserts:
        return
    points = sorted(inserts)
    new_words = {}
    for a, w in asm.words.items():
        if a in inserts:
            continue
        shift = 0
        for p in points:
            if a > p:
                shift += 1
        new_words[a + shift] = w
    for p, w in inserts.items():
        new_words[p] = w
    asm.words = new_words
    # The labels after the insertion points move with their code.
    for name, la in list(asm.labels.items()):
        shift = 0
        for p in points:
            if la > p:
                shift += 1
        if shift:
            asm.labels[name] = la + shift


def main():
    ap = argparse.ArgumentParser(
        description="assemble a protocol program for the Jane Street "
                    "protocol emulator")
    ap.add_argument("source", help="the .asm source file")
    ap.add_argument("-o", "--output", required=True, help="the .hex output")
    ap.add_argument("--listing", help="write a human-readable listing here")
    ap.add_argument("--clock-hz", type=int, default=None,
                    help="the chip's clock frequency in Hz. Defaults to "
                         "the clock the chip was timed for, read from "
                         "src/config.json's CLOCK_PERIOD.")
    args = ap.parse_args()

    asm = Assembler(clock_hz=args.clock_hz)
    includes = set()
    clock_hz = asm.clock_hz

    # The clock is a built-in symbol, so a program can derive its bit
    # periods instead of hard-coding them:
    #
    #     .equ uart_bit_period, CLOCK_HZ / 9600
    #
    # The default comes from the chip's OWN configuration -- the
    # CLOCK_PERIOD that src/config.json asks the flow to time the design
    # against -- so the assembler and the silicon cannot drift apart.
    # That drift is not hypothetical: the clock moved 17 ns -> 25 ns and
    # every hard-coded bit period in programs/ became two thirds of the
    # rate it claimed.
    #
    # The symbol lives on the Assembler, so anything that embeds the
    # assembler -- a test, a host tool -- gets the same clock the command
    # line does.

    with open(args.source) as f:
        for line in f:
            assemble_line(asm, line, includes)

    resolve_jumps(asm)

    if not asm.words:
        print(f"jas: {args.source} assembled to zero instructions",
              file=sys.stderr)
        return 1

    top = max(asm.words) + 1
    with open(args.output, "w") as out:
        for addr in range(top):
            out.write(f"{asm.words.get(addr, 0):08x}\n")

    if args.listing:
        with open(args.listing, "w") as out:
            for addr in sorted(asm.words):
                word = asm.words[addr]
                names = [n for n, a in asm.labels.items() if a == addr]
                tag = f" <{','.join(names)}>" if names else ""
                out.write(f"{addr:04x}  {word:08x}{tag}\n")

    print(f"jas: {args.source} -> {args.output} "
          f"({len(asm.words)} words, {top} slots, clock {clock_hz} Hz)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
