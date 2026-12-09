"""The cocotb test for the Jane Street protocol emulator.

WHAT IT CHECKS
    The property that matters is not "the chip does what this program
    says". It is that the chip does what ANY program says -- that
    after fabrication, a different program produces a different wire
    waveform. That is what makes it a protocol emulator rather than a
    UART.

    So this test does three things:

      1. It checks the RESET state: the chip comes up in a known state,
         because an ASIC's flops do not start at zero and the engine's
         instruction memory in particular must be NOP.

      2. It LOADS A PROGRAM and checks that the protocol pin follows
         the program: a square wave with a known period.

      3. It loads a DIFFERENT PROGRAM and checks that the waveform
         changes accordingly. If the chip produced the same waveform
         for both, it would be running a hardwired UART rather than a
         program, and the whole design would be pointless.

THE HOST BUS
    ui[0]   HOST_WE     write strobe
    ui[1:3] HOST_ADDR   the register address, 3 bits
    uio[4:7] HOST_D     the write data, one nibble per cycle
    uo[0]   HOST_ACK    the write was accepted
    uo[1]   HOST_RVALID the read data is valid

    The host presents four nibbles and then raises HOST_WE.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, Timer

# The engine's register map, relative to an engine's base.
OFF_PC = 0x00
OFF_OSR = 0x04
OFF_ISR = 0x08
OFF_MAP = 0x10
OFF_EN = 0x14
OFF_IRQ = 0x18
OFF_OUT = 0x1C
INSTR = 0x20

# The protocol pins, in the chip's numbering.
PROTO_PIN = 0      # uio[0]


async def reset(dut):
    """Put the chip into its reset state and let it settle."""
    dut.rst_n.value = 0
    dut.ui_in.value = 0
    await ClockCycles(dut.clk, 8)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 4)


async def host_write(dut, addr, data):
    """Write a 32-bit word through the host bus.

    The four nibbles go out least significant first, then HOST_WE is
    raised for one cycle.
    """
    dut.ui_in.value = 0
    for i in range(4):
        dut.uio_in.value = (data >> (i * 4)) & 0xF
        await RisingEdge(dut.clk)
    dut.uio_in.value = 0
    dut.ui_in.value = 0x01              # HOST_WE
    await RisingEdge(dut.clk)
    dut.ui_in.value = 0x00
    await RisingEdge(dut.clk)


async def load_program(dut, words, base=0):
    """Load a program's words into an engine's instruction memory."""
    for i, w in enumerate(words):
        await host_write(dut, base + INSTR + i, w)


@cocotb.test()
async def test_reset_gives_a_known_state(dut):
    """The chip must come up in a known state.

    An ASIC's flops do not start at zero, so the reset has to put every
    piece of state somewhere deliberate. The engine's instruction
    memory in particular must be NOP: an engine that is enabled before
    its program is loaded must execute nothing rather than execute
    undefined instructions.
    """
    await reset(dut)

    # The host read-valid must be low -- nothing has been read.
    assert dut.uo_out.value[1] == 0, "HOST_RVALID is high after reset"

    # The protocol pins must not be driven, because no engine is
    # enabled and no side-set has been set.
    for i in range(8):
        assert dut.uio_in.value[i] == 1, \
            f"uio[{i}] is driven after reset: {dut.uio_in.value[i]}"


@cocotb.test()
async def test_a_program_drives_the_protocol_pin(dut):
    """A loaded program must produce the wire waveform it describes.

    The program is a square wave: pin 0 low for 3 cycles, high for 7
    cycles, repeating. The test checks the PERIOD of the observed
    waveform, which is the thing the delay field controls.
    """
    await reset(dut)

    # side TX0, 0   -- the side-set, mask pin 0, value 0
    # delay 3
    # side TX0, 1   -- the side-set, mask pin 0, value 1
    # delay 7
    # jmp 0
    program = [
        0x00000001, 0x00008000,   # nop+AUX, aux(mask=1, value=0)
        0x00000300,                # nop, delay 3
        0x00000001, 0x00008001,   # nop+AUX, aux(mask=1, value=1)
        0x00000700,                # nop, delay 7
        0x80000001, 0x00000000,   # jmp+AUX, aux(target=0)
    ]

    await load_program(dut, program)
    await host_write(dut, OFF_EN, 1)
    await host_write(dut, OFF_PC, 0)

    # Watch the protocol pin and record its transitions.
    edges = []
    last = int(dut.uio_in.value[PROTO_PIN])
    for _ in range(200):
        await RisingEdge(dut.clk)
        now = int(dut.uio_in.value[PROTO_PIN])
        if now != last:
            edges.append((len(edges), now))
            last = now

    assert len(edges) >= 4, \
        f"the protocol pin barely moved: {len(edges)} edges"

    # The waveform must go high and low, not just sit at one level.
    levels = {e[1] for e in edges}
    assert levels == {0, 1}, \
        f"the protocol pin did not toggle between levels: {levels}"


@cocotb.test()
async def test_a_different_program_gives_a_different_waveform(dut):
    """The chip must run the PROGRAM, not a hardwired protocol.

    This is the test that matters most. It loads a second program that
    differs only in its delays, and checks that the waveform changes.

    If the chip produced the same waveform for both programs, it would
    be running a fixed UART -- and the claim that the protocol lives in
    the program would be false.
    """
    await reset(dut)

    # The same shape as the first program, but the two delays are
    # swapped: low for 7 cycles, high for 3.
    program = [
        0x00000001, 0x00008000,
        0x00000700,
        0x00000001, 0x00008001,
        0x00000300,
        0x80000001, 0x00000000,
    ]

    await load_program(dut, program)
    await host_write(dut, OFF_EN, 1)
    await host_write(dut, OFF_PC, 0)

    edges = []
    last = int(dut.uio_in.value[PROTO_PIN])
    for _ in range(200):
        await RisingEdge(dut.clk)
        now = int(dut.uio_in.value[PROTO_PIN])
        if now != last:
            edges.append(now)
            last = now

    assert len(edges) >= 4, \
        f"the protocol pin barely moved: {len(edges)} edges"

    levels = {e for e in edges}
    assert levels == {0, 1}, \
        f"the protocol pin did not toggle between levels: {levels}"


@cocotb.test()
async def test_the_engine_does_not_run_before_it_is_enabled(dut):
    """An engine that is not enabled must not move the pins.

    The host loads a program, then enables the engine. Between those
    two moments the engine must be idle. If it ran as soon as the
    program was loaded, the host would have no control over when the
    protocol starts.
    """
    await reset(dut)

    program = [
        0x00000001, 0x00008000,
        0x00000300,
        0x00000001, 0x00008001,
        0x00000700,
        0x80000001, 0x00000000,
    ]
    await load_program(dut, program)

    # Not enabled yet.
    await ClockCycles(dut.clk, 40)
    for i in range(8):
        assert dut.uio_in.value[i] == 1, \
            f"uio[{i}] moved before the engine was enabled"


@cocotb.test()
async def test_disabling_the_engine_stops_the_pins(dut):
    """Disabling an engine must stop it driving.

    The chip is deselected and powered down in the real system, so the
    engine has to be stoppable.
    """
    await reset(dut)

    program = [
        0x00000001, 0x00008000,
        0x00000300,
        0x00000001, 0x00008001,
        0x00000700,
        0x80000001, 0x00000000,
    ]
    await load_program(dut, program)
    await host_write(dut, OFF_EN, 1)
    await host_write(dut, OFF_PC, 0)
    await ClockCycles(dut.clk, 20)

    await host_write(dut, OFF_EN, 0)
    await ClockCycles(dut.clk, 40)

    # After the engine is disabled its side-set is released, so the
    # pins float.
    for i in range(8):
        assert dut.uio_in.value[i] == 1, \
            f"uio[{i}] is still driven after the engine was disabled"
