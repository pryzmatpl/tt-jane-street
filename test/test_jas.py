"""Tests for the jas assembler.

These are the tests that need no simulator, so they run everywhere --
including in the Tiny Tapeout CI, which does not have a Verilog
simulator installed by default.

The point of these tests is that the instruction format is a CONTRACT
between the assembler and the silicon. If the assembler encodes a delay
in the wrong bits, the chip will execute a program that means something
else -- and the symptom will be a protocol that works at one baud rate
and not another, which is a horrible thing to debug in hardware.

So the encoding is pinned down here, bit by bit.
"""

import os
import sys

import pytest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "tools"))

import jas  # noqa: E402


# ── the instruction format ────────────────────────────────────────────

def test_the_opcode_is_one_hot_in_the_top_eight_bits():
    """The opcode is compared against literals, so it must be one-hot.

    NOP is the exception: it is the ALL-ZERO word, not one-hot. An
    instruction memory that has been reset holds NOP, and an all-zero
    word is the one thing that can be relied on to mean "do nothing"
    with no decoding logic at all.

    The check is on the ENCODED word, not on the assembler's internal
    table: the table holds the opcode's BIT INDEX, and the encoder
    turns it into the one-hot field. What reaches the silicon is the
    one-hot field, so that is what is pinned down here.
    """
    for name in jas.OPCODES:
        word = jas.encode(name)
        opcode = (word >> 24) & 0xFF
        if name == "nop":
            assert opcode == 0, "nop must be the all-zero opcode"
            continue
        assert bin(opcode).count("1") == 1, \
            f"{name} does not encode to a one-hot opcode: {opcode:#04x}"
        assert opcode != 0, f"{name} encodes to the nop opcode"

    # The opcode field is the top eight bits of the word.
    assert jas.OPCODE_BITS == 8
    assert jas.OPCODE_SHIFT == 24


def test_the_encoded_opcodes_are_the_ones_the_chip_decodes():
    """The assembler's opcodes must be the chip's opcodes, exactly.

    This is the whole contract between the assembler and the silicon.
    If the chip decodes 0x08 for OUT and the assembler emits 0x04 for
    it, then every OUT in every program becomes an IN, and the symptom
    is a chip that speaks a protocol nobody wrote -- the failure mode
    this whole project exists to avoid.

    The chip's opcodes are one-hot in the top eight bits:
    NOP 0x00, SET 0x02, IN 0x04, OUT 0x08, PUSH 0x10, POP 0x20,
    WAIT 0x40, JMP 0x80.
    """
    expected = {
        "nop":  0x00,
        "set":  0x02,
        "in":   0x04,
        "out":  0x08,
        "push": 0x10,
        "pop":  0x20,
        "wait": 0x40,
        "jmp":  0x80,
    }
    for name, opcode in expected.items():
        word = jas.encode(name)
        assert (word >> 24) & 0xFF == opcode, \
            f"{name} encodes to opcode {((word >> 24) & 0xFF):#04x}, " \
            f"but the chip decodes {opcode:#04x}"


def test_the_delay_field_is_sixteen_bits():
    """The delay has to reach a UART bit period at a usable baud rate.

    At 60 MHz, 9600 baud needs 6250 cycles per bit. A delay field that
    cannot hold 6250 cannot express a UART bit period, and a protocol
    emulator that cannot speak UART is not a protocol emulator.
    """
    word = jas.encode("nop", delay=6250)
    assert (word >> 8) & 0xFFFF == 6250

    # And the top of the range fits too.
    word = jas.encode("nop", delay=0xFFFF)
    assert (word >> 8) & 0xFFFF == 0xFFFF


def test_a_delay_that_is_too_big_is_refused():
    with pytest.raises(ValueError):
        jas.encode("nop", delay=0x10000)


def test_the_pin_field_is_five_bits():
    word = jas.encode("in", pin=31)
    assert (word >> 3) & 0x1F == 31
    with pytest.raises(ValueError):
        jas.encode("in", pin=32)


def test_the_side_set_mask_covers_every_protocol_pin():
    """One bit per pin. Fourteen protocol pins need fourteen bits."""
    word = jas.encode_aux(0x7FFF, 0)
    assert (word >> 15) & 0x7FFF == 0x7FFF

    # Every protocol pin can be named in the mask.
    for pin in range(14):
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
    """The AUX flag is bit 0 of the instruction word.

    It is bit 0 because bit 0 is the one bit in the instruction word
    that nothing else needs: the opcode is above it, the delay is
    above that, and the pin and the level are above that.
    """
    word = jas.encode("nop", aux=True)
    assert word & 1 == 1

    word = jas.encode("nop", aux=False)
    assert word & 1 == 0


def test_a_jump_target_is_six_bits():
    """Sixty-four instruction words, so a six-bit target."""
    word = jas.encode_target(63)
    assert word == 63
    with pytest.raises(ValueError):
        jas.encode_target(64)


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
    """SPI and I2C programs name pins by their protocol role."""
    assert jas.parse_pin("SCLK") == jas.parse_pin("TX0")
    assert jas.parse_pin("MOSI") == jas.parse_pin("TX1")
    assert jas.parse_pin("MISO") == jas.parse_pin("RX0")
    assert jas.parse_pin("CS_N") == jas.parse_pin("TX2")
    assert jas.parse_pin("SCL") == jas.parse_pin("TX0")
    assert jas.parse_pin("SDA") == jas.parse_pin("TX1")


def test_an_unknown_pin_is_refused():
    with pytest.raises(ValueError):
        jas.parse_pin("NOT_A_PIN")


# ── the assembler, end to end ────────────────────────────────────────

def assemble(text, tmp_path=None):
    """Assemble a program and return the words."""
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

    The layout, once the jump targets are inserted, is:

        0  delay 1        <- start
        1  jmp start
        2  target = 0
        3  delay 1        <- second
        4  jmp second
        5  target = 3

    The second jump's target is 3, not 2: the first jump's auxiliary
    word occupies slot 2, so everything after it moved up by one.
    """
    asm = assemble(
        "start:\n"
        "  delay 1\n"
        "  jmp start\n"
        "second:\n"
        "  delay 1\n"
        "  jmp second\n"
    )
    assert asm.labels["start"] == 0
    assert asm.labels["second"] == 3

    # The first jump targets start, which is 0.
    assert asm.words[2] == 0
    # The second jump targets second, which is 3 -- not 2, which is
    # where it would be if the first jump's target word did not count.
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
    with pytest.raises(ValueError):
        jas.resolve_jumps(asm)


def _delays(asm):
    """Every non-zero delay in an assembled program.

    asm.words is a DICT -- address to word -- so iterating it yields
    the ADDRESSES, not the words. A test that iterates it directly
    reads the addresses as if they were instruction words, and every
    delay comes out zero.
    """
    words = asm.words.values() if isinstance(asm.words, dict) else asm.words
    return {(w >> 8) & 0xFFFF for w in words if ((w >> 8) & 0xFFFF)}


# ── the example programs ──────────────────────────────────────────────

@pytest.mark.parametrize("name", ["demo", "uart", "spi", "i2c"])
def test_every_example_program_assembles(name):
    """An example that does not assemble is a broken example."""
    here = os.path.dirname(__file__)
    path = os.path.join(here, "..", "programs", f"{name}.asm")
    if not os.path.exists(path):
        pytest.skip(f"{name}.asm is not present")

    asm = jas.Assembler()
    with open(path) as f:
        for line in f:
            jas.assemble_line(asm, line, set())
    jas.resolve_jumps(asm)

    assert asm.words, f"{name}.asm assembled to nothing"

    # Every word must fit in the engine's instruction memory.
    assert max(asm.words) < 64, f"{name}.asm does not fit in 64 words"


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

def test_the_host_can_override_a_symbol_the_included_file_defines():
    """The include's .equ must not take the host's value back.

    uart.asm documents this:

        .equ uart_bit_period, 6250
        .include uart.asm

    and says "the host overrides them with its own .equ before the
    .include, so a program can pick any baud rate".

    IT DID NOT WORK. The .equ inside uart.asm was processed AFTER the
    host's and simply overwrote it, so a program that asked for 115200
    baud got 9600 -- silently, and with no symptom other than a
    waveform ten times too slow.

    This is the test that would have caught it. It assembles the real
    uart.asm, with an override in front of it, and checks that the
    OVERRIDE is what reaches the program.
    """
    here = os.path.dirname(__file__)
    uart = os.path.join(here, "..", "programs", "uart.asm")
    if not os.path.exists(uart):
        pytest.skip("uart.asm is not present")

    # 115200 baud at 60 MHz is 260.4 cycles per bit.
    #
    # The program is assembled through a REAL .include, from the
    # programs directory, because that is the path the bug was in. A
    # test that assembles uart.asm's lines inline would not go through
    # do_include at all, and would pass whatever the include did.
    asm = jas.Assembler()
    includes = set()

    cwd = os.getcwd()
    os.chdir(os.path.join(here, "..", "programs"))
    try:
        jas.assemble_line(asm, ".equ uart_bit_period, 260\n", includes)
        jas.assemble_line(asm, ".equ uart_half_bit, 130\n", includes)
        jas.assemble_line(asm, ".include uart.asm\n", includes)
    finally:
        os.chdir(cwd)
    jas.resolve_jumps(asm)

    delays = _delays(asm)
    assert 260 in delays, (
        "the host's .equ was overwritten by the included file's: "
        f"the delays are {sorted(delays)}"
    )
    assert 6250 not in delays, (
        "the included file's default bit period reached the program: "
        f"the delays are {sorted(delays)}"
    )

def test_the_included_file_still_works_on_its_own():
    """The override must not break the default.

    uart.asm assembles with its own 9600 baud defaults when it is
    included with nothing in front of it, and that has to stay true.
    """
    here = os.path.dirname(__file__)
    uart = os.path.join(here, "..", "programs", "uart.asm")
    if not os.path.exists(uart):
        pytest.skip("uart.asm is not present")

    asm = jas.Assembler()
    includes = set()

    cwd = os.getcwd()
    os.chdir(os.path.join(here, "..", "programs"))
    try:
        jas.assemble_line(asm, ".include uart.asm\n", includes)
    finally:
        os.chdir(cwd)
    jas.resolve_jumps(asm)

    delays = _delays(asm)
    assert 6250 in delays, (
        f"uart.asm on its own does not use its own bit period: {sorted(delays)}"
    )
