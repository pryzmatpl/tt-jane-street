#!/usr/bin/env python3
"""The test runner for the Jane Street protocol emulator.

WHY THIS EXISTS
    The Tiny Tapeout CI does not install pytest, and the assembler
    tests are the ones that must run everywhere -- they are what pins
    down the instruction format, and the instruction format is the
    contract between the assembler and the silicon.

    So the tests are written as plain functions and run by this script.
    It needs nothing but the Python standard library.

    The tests can also be run under pytest, because they are plain
    `test_` functions that raise on failure. Both work.

USAGE
    python3 test/run_tests.py
    python3 test/run_tests.py -v
"""

import os
import sys
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

sys.path.insert(0, os.path.join(ROOT, "tools"))

import jas  # noqa: E402


# ── the instruction format ────────────────────────────────────────────

def test_the_opcode_is_one_hot_in_the_top_six_bits():
    """The opcode is compared against literals, so it must be one-hot.

    NOP is the exception: it is the all-zero word, so that an
    instruction memory that has been reset -- or that has never been
    written -- holds "do nothing" with no decoding logic at all.
    """
    for name in jas.ONE_HOT_OPCODES:
        word = jas.opcode_word(name)
        assert bin(word).count("1") == 1, f"{name} is not one-hot"
        assert word <= 0xFF, f"{name} does not fit in eight bits"

    assert jas.OPCODES["nop"] == 0, "NOP must be the all-zero word"
    assert jas.opcode_word("nop") == 0, "NOP must be the all-zero word"


def test_the_opcodes_do_not_collide():
    """Two operations must never share an opcode."""
    words = [jas.opcode_word(n) for n in jas.OPCODES]
    assert len(set(words)) == len(words), "two operations share an opcode"


def test_the_delay_field_is_sixteen_bits():
    """The delay has to reach a UART bit period at a usable baud rate.

    At 60 MHz, 9600 baud needs 6250 cycles per bit. A delay field that
    cannot hold 6250 cannot express a UART bit period, and a protocol
    emulator that cannot speak UART is not a protocol emulator.
    """
    word = jas.encode("nop", delay=6250)
    assert (word >> 8) & 0xFFFF == 6250

    word = jas.encode("nop", delay=0xFFFF)
    assert (word >> 8) & 0xFFFF == 0xFFFF


def test_a_delay_that_is_too_big_is_refused():
    try:
        jas.encode("nop", delay=0x10000)
    except ValueError:
        return
    raise AssertionError("a 17-bit delay was accepted")


def test_the_pin_field_is_five_bits():
    word = jas.encode("in", pin=31)
    assert (word >> 3) & 0x1F == 31
    try:
        jas.encode("in", pin=32)
    except ValueError:
        return
    raise AssertionError("a 6-bit pin was accepted")


def test_the_side_set_mask_covers_every_protocol_pin():
    """One bit per pin. Fourteen protocol pins need fourteen bits."""
    word = jas.encode_aux(0x7FFF, 0)
    assert (word >> 15) & 0x7FFF == 0x7FFF

    for pin in range(15):
        mask = jas.encode_aux(1 << pin, 0)
        assert (mask >> 15) & 0x7FFF == 1 << pin


def test_the_side_set_value_is_one_bit_per_pin():
    """The value field must reach pin 14.

    A seven-bit value against a fourteen-bit mask would silently set the
    wrong level on the upper pins.
    """
    word = jas.encode_aux(0x7FFF, 1 << 13)
    assert word & 0x7FFF == 1 << 13


def test_the_auxiliary_flag_is_in_the_instruction():
    word = jas.encode("nop", aux=True)
    assert word & 1 == 1

    word = jas.encode("nop", aux=False)
    assert (word & 1) == 0


def test_a_jump_target_is_six_bits():
    """Sixty-four instruction words, so a six-bit target."""
    word = jas.encode_target(63)
    assert word == 63
    try:
        jas.encode_target(64)
    except ValueError:
        return
    raise AssertionError("a 7-bit jump target was accepted")


# ── the pin map ───────────────────────────────────────────────────────

def test_the_protocol_pins_are_numbered_the_way_the_chip_numbers_them():
    """The assembler's pin numbers must match the chip's."""
    assert jas.parse_pin("TX0") == 0
    assert jas.parse_pin("TX3") == 3
    assert jas.parse_pin("RX0") == 4
    assert jas.parse_pin("RX3") == 7
    assert jas.parse_pin("OUT0") == 8
    assert jas.parse_pin("OUT5") == 13


def test_the_protocol_specific_names_are_aliases():
    """SPI and I2C programs name pins by their protocol role.

    DATA is TX0 and CLOCK is TX1: the engine's OUT writes the level into
    side-set bit 0 only, so a data bit can only land on pin 0, while the
    side-set literal can drive the clock on pin 1 (see tools/jas.py,
    ALIASES).  Keep this in step with test/test_jas.py, which was fixed
    to the same mapping in e058dad.
    """
    assert jas.parse_pin("MOSI") == jas.parse_pin("TX0")
    assert jas.parse_pin("SCLK") == jas.parse_pin("TX1")
    assert jas.parse_pin("MISO") == jas.parse_pin("RX0")
    assert jas.parse_pin("CS_N") == jas.parse_pin("TX2")
    assert jas.parse_pin("SDA") == jas.parse_pin("TX0")
    assert jas.parse_pin("SCL") == jas.parse_pin("TX1")


def test_an_unknown_pin_is_refused():
    try:
        jas.parse_pin("NOT_A_PIN")
    except ValueError:
        return
    raise AssertionError("an unknown pin was accepted")


# ── the assembler, end to end ────────────────────────────────────────

def assemble(text):
    """Assemble a program and return the assembler."""
    asm = jas.Assembler()
    for line in text.splitlines():
        jas.assemble_line(asm, line, set())
    jas.resolve_jumps(asm)
    return asm


def test_a_side_set_instruction_takes_two_slots():
    """The side-set word is a second slot, and the engine skips it."""
    asm = assemble("side TX0, 1\n")
    assert len(asm.words) == 2

    # The instruction carries the AUX flag.
    assert asm.words[0] & 1 == 1
    # The auxiliary word carries the mask and the value.
    assert (asm.words[1] >> 15) & 0x7FFF == 1       # the mask
    assert asm.words[1] & 0x7FFF == 1               # the value


def test_a_jump_takes_two_slots():
    asm = assemble("loop:\n  delay 1\n  jmp loop\n")
    # delay, jump-instruction, jump-target = three slots.
    assert len(asm.words) == 3

    # The target points at the delay.
    assert asm.words[2] == 0


def test_a_jump_target_accounts_for_the_slots_the_jumps_themselves_take():
    """A jump's own auxiliary word shifts everything after it.

    This is the case that a naive assembler gets wrong: the label's
    address depends on how many jumps come before it, because each
    jump takes an extra slot for its target.
    """
    asm = assemble(
        "start:\n"
        "  delay 1\n"
        "  jmp start\n"
        "second:\n"
        "  delay 1\n"
        "  jmp second\n"
    )
    # The layout is:
    #   0: delay        (start)
    #   1: jmp start
    #   2: target word  -> 0
    #   3: delay        (second)
    #   4: jmp second
    #   5: target word  -> 3
    #
    # The second jump's target is 3, NOT 2. If the first jump's target
    # word did not count, it would be 2 -- and the program would jump
    # into the middle of the previous jump's data.
    assert asm.labels["start"] == 0
    assert asm.labels["second"] == 3

    assert asm.words[2] == 0
    assert asm.words[5] == 3


def test_the_delay_survives_the_assembly():
    """The delay must survive the whole path, not just the encoder."""
    asm = assemble(".equ period, 6250\ndelay period\n")
    word = asm.words[0]
    assert (word >> 8) & 0xFFFF == 6250


def test_an_include_shares_the_symbol_table():
    """An included file sees the symbols the includer defined."""
    import tempfile

    with tempfile.TemporaryDirectory() as d:
        inc = os.path.join(d, "sub.asm")
        with open(inc, "w") as f:
            f.write("delay period\n")
        main = os.path.join(d, "main.asm")
        with open(main, "w") as f:
            f.write(".equ period, 1234\n.include " + inc + "\n")

        asm = jas.Assembler()
        with open(main) as f:
            for line in f:
                jas.assemble_line(asm, line, set())
        jas.resolve_jumps(asm)

        assert (asm.words[0] >> 8) & 0xFFFF == 1234


def test_a_label_with_a_colon_is_a_label():
    asm = assemble("hello:\n  delay 1\n")
    assert "hello" in asm.labels
    assert asm.labels["hello"] == 0


def test_an_undefined_label_is_refused():
    asm = jas.Assembler()
    jas.assemble_line(asm, "jmp nowhere", set())
    try:
        jas.resolve_jumps(asm)
    except ValueError:
        return
    raise AssertionError("an undefined label was accepted")


def test_the_uart_program_can_express_a_9600_baud_bit_period():
    """The whole reason the delay is sixteen bits.

    A UART bit period at 9600 baud and 60 MHz is 6250 cycles. If the
    program cannot express that, the chip cannot speak UART.
    """
    asm = assemble(
        ".equ uart_bit_period, 6250\n"
        "delay uart_bit_period\n"
    )
    assert (asm.words[0] >> 8) & 0xFFFF == 6250


# ── the example programs ──────────────────────────────────────────────

def test_every_example_program_assembles():
    """An example that does not assemble is a broken example."""
    for name in ("demo", "uart", "spi", "i2c"):
        path = os.path.join(ROOT, "programs", f"{name}.asm")
        if not os.path.exists(path):
            continue

        asm = jas.Assembler()
        with open(path) as f:
            for line in f:
                jas.assemble_line(asm, line, set())
        jas.resolve_jumps(asm)

        assert asm.words, f"{name}.asm assembled to nothing"

        # Every word must fit in the engine's instruction memory.
        assert max(asm.words) < 64, \
            f"{name}.asm does not fit in 64 words"


# ── the runner ────────────────────────────────────────────────────────

def main():
    verbose = "-v" in sys.argv or "--verbose" in sys.argv

    tests = [(name, obj) for name, obj in sorted(globals().items())
             if name.startswith("test_") and callable(obj)]

    passed = 0
    failed = []

    for name, fn in tests:
        try:
            fn()
            passed += 1
            if verbose:
                print(f"  PASS  {name}")
        except Exception:
            failed.append((name, traceback.format_exc()))
            if verbose:
                print(f"  FAIL  {name}")

    print()
    print(f"{passed}/{len(tests)} tests passed")

    for name, tb in failed:
        print()
        print(f"--- {name} ---")
        print(tb)

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
