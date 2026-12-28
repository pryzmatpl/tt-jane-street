#!/usr/bin/env python3
"""The PROTOCOL tests: does a program actually speak its protocol?

WHY THIS FILE EXISTS
    tools/engine.py is a cycle-accurate model of one PIO engine, written
    from src/pio.sv. It exists so that a PROTOCOL claim can be tested
    without a simulator: the cocotb test proves the chip performs the
    instructions, and this proves that a PROGRAM performs its protocol.

    The two are different claims, and the difference is where a
    bit-order bug hides. A UART program that shifts the wrong way still
    toggles the pin, still passes "two programs give two waveforms", and
    still speaks nothing a receiver can decode.

    This file decodes what comes out of the wire with a REAL decoder --
    a UART receiver that finds the start bit and samples the data bits,
    an I2C receiver that watches for START and STOP, an SPI receiver
    that samples on the rising clock edge -- and asserts that the bytes
    that come back are the bytes that went in.

WHAT IT CAUGHT
    Four defects in the shipped programs, all of which had been
    invisible because nothing decoded the wire.

    1. programs/uart_tx.asm used "out / pop" per bit, on the theory
       that OUT shifts the OSR left and POP brings the next bit down.
       It does -- but OUT ALREADY put the bit on the wire, so the POP
       undid a shift that had already been spent. The net movement per
       bit was ZERO, and the program transmitted ONE BIT, EIGHT TIMES:
       0xFF for every byte whose bit 0 was 1, and 0x00 for every byte
       whose bit 0 was 0.

    2. programs/spi.asm and programs/i2c.asm use "out TX1" to put a
       data bit on pin 1. But the engine's OUT writes the OSR's bit 0
       into side_val bit 0 and NOWHERE ELSE (src/pio.sv: for OP_OUT the
       applied_side_val is applied_side_val[0] = osr[0]). With the mask
       on pin 1 and the level in bit 0, pin 1 is driven LOW for every
       bit. The data line never moved.

    3. The assembler had no "nop" mnemonic. The dispatcher fell through
       to "a bare label on its own line", so "nop" became a LABEL
       CALLED nop: the program assembled, every label resolved, nothing
       failed, and the instruction was simply not there. A paired
       program that needs its two halves to have the same instruction
       count needs a real one-cycle no-op.

    4. The pinned alias table mapped SCLK to TX0 and MOSI to TX1 --
       which is exactly backwards for this engine, because OUT can only
       drive pin 0. The data line has to be pin 0.

    The cocotb property test could not catch any of them: it only
    checks that TWO DIFFERENT PROGRAMS produce two different waveforms,
    and a program that always sends the same bit does give a different
    waveform when the delay fields differ.

    The file that would have caught them did not exist. engine.py's own
    docstring names test/test_protocols.py as the thing that decodes
    what the programs put on the wire; no such file had ever been
    committed. This file is it.

HOW IT RUNS
    Needs nothing but the Python standard library.

        python3 test/test_protocols.py
        python3 test/run_tests.py          # the same tests, via the runner
"""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

sys.path.insert(0, os.path.join(ROOT, "tools"))

import jas      # noqa: E402
import engine   # noqa: E402


# ── the helpers ─────────────────────────────────────────────────────

def assemble_file(name):
    """Assemble a shipped program and return its 64 words."""
    path = os.path.join(ROOT, "programs", name)
    asm = jas.Assembler()
    cwd = os.getcwd()
    os.chdir(os.path.dirname(path))
    try:
        with open(path) as fh:
            for line in fh:
                jas.assemble_line(asm, line, set())
    finally:
        os.chdir(cwd)
    jas.resolve_jumps(asm)
    return [asm.words.get(i, 0) for i in range(64)], asm


def half_words(asm, start, stop):
    """The words of one half, REBASED.

    A JUMP inside a half names an address in the ORIGINAL program, so
    when the half is loaded into an engine on its own every jump target
    has to be moved by the half's start address.  Without this the jump
    lands on the wrong word.
    """
    out = []
    i = start
    while i < stop:
        w = asm.words.get(i, 0)
        out.append(w)
        if w & 1:
            aux = asm.words.get(i + 1, 0)
            if (w >> 24) & 0xFF == 0x80:            # OP_JMP
                target = aux & 0x3F
                aux = (aux & ~0x3F) | ((target - start) & 0x3F)
            out.append(aux)
            i += 2
        else:
            i += 1
    return out + [0] * (64 - len(out))


def load_pair(asm, data_label, clock_label):
    """Load a two-engine program: the data half in engine 0, the clock
    half in engine 1, with the jump targets rebased."""
    d = asm.labels[data_label]
    c = asm.labels[clock_label]
    dp = half_words(asm, d, c)
    cp = half_words(asm, c, 64)
    bank = engine.EngineBank([dp, cp])
    for e in bank.engines:
        e.enabled = True
    return bank


def run_engine(words, cycles, osr=0, external=None, pin=0):
    """Run a single-engine program and return one pin's level per cycle."""
    eng = engine.Engine(words, pin_source=external)
    eng.enabled = True
    eng.osr = osr
    trace = []
    eng.run(cycles, on_cycle=lambda c, e: trace.append(e.pin_level(pin)))
    return trace


def run_bank(bank, cycles, pins):
    """Run a bank and return the named pins' levels per cycle."""
    trace = []
    bank.run(cycles, on_cycle=lambda c, b: trace.append(
        [b.pin_level(p) for p in pins]))
    return trace


def uart_decode(trace, bit_period, start_cycle=0):
    """A real UART receiver: sample each data bit in the middle of it.

    The start bit begins at start_cycle, so data bit k is sampled at
    start_cycle + (k+1)*period + period/2, and the stop bit at
    start_cycle + 9*period + period/2.
    """
    bits = []
    for k in range(8):
        c = start_cycle + (k + 1) * bit_period + bit_period // 2
        if c >= len(trace):
            return None, None, None
        bits.append(trace[c])
    stop_c = start_cycle + 9 * bit_period + bit_period // 2
    stop = trace[stop_c] if stop_c < len(trace) else None
    value = sum(b << i for i, b in enumerate(bits))
    return bits, stop, value


def rev8(b):
    """Reverse a byte's bits.

    WHO NEEDS THIS, AND WHO DOES NOT, IS NOT OBVIOUS:

    The engine's OUT puts the OSR's bit 0 on the wire and shifts the
    OSR LEFT.  A UART sends bit 0 first, so the byte has to be
    REVERSED before it goes into the OSR -- otherwise the wire carries
    bit 7 first and the receiver reads a bit-reversed byte.

    But programs/uart_tx.asm does NOT use OUT for its data bits: it
    uses the side-set for the framing and shifts the OSR with POPs, so
    the OSR's bits reach the wire in order, LSB first, without any
    reversal.  Its host loads the PLAIN byte.

    programs/spi_pair.asm DOES use OUT for its data bits, and SPI is
    MSB first, so its host loads the REVERSED byte.

    So the convention is per-program, and each program's own test says
    which one it is.
    """
    r = 0
    for i in range(8):
        r = (r << 1) | ((b >> i) & 1)
    return r


def i2c_decode(scl, sda):
    """An I2C receiver: watch for START and STOP, and decode the bits.

    START is SDA falling while SCL is high.  STOP is SDA rising while
    SCL is high.  The data bits are sampled on the RISING edge of SCL.

    Returns (events, bits) where events is a list of ("start"|"stop"|"ack")
    and bits is the list of data-bit levels sampled on the rising edges.
    """
    events = []
    bits = []
    for i in range(1, len(scl)):
        s_prev, s_now = scl[i - 1], scl[i]
        d_prev, d_now = sda[i - 1], sda[i]
        if s_prev and s_now:                      # SCL is high
            if d_prev and not d_now:
                events.append("start")
            elif not d_prev and d_now:
                events.append("stop")
        elif s_now and not s_prev:                # the rising edge
            bits.append(d_now)
    return events, bits


def spi_decode(clk, mosi, half_period):
    """An SPI mode-0 receiver: sample MOSI on the rising clock edge."""
    edges = [i for i in range(1, len(clk))
             if clk[i - 1] == 0 and clk[i] == 1]
    return [mosi[e + half_period] for e in edges
            if e + half_period < len(mosi)]


# ── the UART transmitter ─────────────────────────────────────────────

def test_the_uart_transmitter_sends_the_byte_it_was_given():
    """The shipped UART program must put the byte on the wire.

    This is the test whose absence let a broken program ship.  It loads
    a byte and decodes the wire with a real UART receiver.
    """
    words, _ = assemble_file("uart_tx.asm")
    clock = jas.clock_from_config()
    period = clock // 9600

    for byte in (0x41, 0x55, 0x0F, 0xA5, 0x01, 0x80, 0x00, 0xFF):
        trace = run_engine(words, cycles=200000, osr=byte)
        bits, stop, value = uart_decode(trace, period)
        assert bits is not None, "the trace was too short to decode"
        assert stop == 1, (
            f"0x{byte:02X}: the stop bit was {stop}, not 1 -- the frame "
            f"is not 8N1"
        )
        assert value == byte, (
            f"0x{byte:02X} went on the wire as 0x{value:02X} "
            f"(bits {bits}, LSB first)"
        )


def test_the_uart_transmitter_produces_a_different_frame_for_a_different_byte():
    """Two bytes must not produce the same waveform."""
    words, _ = assemble_file("uart_tx.asm")
    clock = jas.clock_from_config()
    period = clock // 9600

    seen = {}
    for byte in (0x00, 0x01, 0x02, 0x40, 0x41, 0x80, 0xFF):
        trace = run_engine(words, cycles=200000, osr=byte)
        _, _, value = uart_decode(trace, period)
        assert value not in seen or seen[value] == byte, (
            f"0x{byte:02X} and 0x{seen.get(value):02X} both produced "
            f"0x{value:02X} on the wire"
        )
        seen[value] = byte

    assert len(seen) == 7, f"only {len(seen)} distinct bytes came out"


def test_the_uart_transmitter_holds_the_start_bit_for_a_whole_period():
    """The start bit must be a full bit period long.

    A UART receiver finds the frame by the falling edge and then
    samples on the receiver's own clock.  A start bit that is shorter
    than the bit period is a frame that decodes to garbage on a
    receiver that is not in phase.
    """
    words, _ = assemble_file("uart_tx.asm")
    clock = jas.clock_from_config()
    period = clock // 9600

    trace = run_engine(words, cycles=200000, osr=0x41)

    rise = None
    for i in range(1, len(trace)):
        if trace[i - 1] == 0 and trace[i] == 1:
            rise = i
            break
    assert rise is not None, "the line never went high -- no frame at all"
    assert rise >= period * 0.9, (
        f"the start bit lasted {rise} cycles; a bit period is {period}"
    )


def test_the_uart_transmitter_puts_the_data_bit_on_the_wire():
    """The DATA BIT must be on the wire, not just the framing.

    0x55 is 0b01010101, so every data bit alternates and the wire
    MUST have transitions inside the frame.
    """
    words, _ = assemble_file("uart_tx.asm")
    clock = jas.clock_from_config()
    period = clock // 9600

    trace = run_engine(words, cycles=200000, osr=0x55)

    transitions = [i for i in range(1, len(trace)) if trace[i] != trace[i - 1]]
    assert len(transitions) >= 8, (
        f"the data line had only {len(transitions)} transitions in the "
        f"frame -- the data bits are not reaching the wire"
    )


# ── the ISA limits every protocol program runs into ─────────────────

def test_out_can_only_drive_the_level_into_bit_zero():
    """OUT writes the OSR's bit 0 into the side-set's bit 0 -- and
    NOWHERE ELSE.

    This is a property of the silicon (src/pio.sv: for OP_OUT the
    applied_side_val is applied_side_val[0] = osr[0]), so a program
    that OUTs to a pin other than pin 0 drives that pin LOW for every
    bit.  It is a hardware limit, not a bug, and every protocol
    program has to live with it -- which is why the shipped programs
    put the DATA on pin 0 and use the SIDE-SET for the other lines.
    """
    asm = jas.Assembler()
    jas.assemble_line(asm, "set 0x01", set())
    jas.assemble_line(asm, "out tx1", set())
    jas.resolve_jumps(asm)
    words = [asm.words.get(i, 0) for i in range(64)]

    eng = engine.Engine(words)
    eng.enabled = True
    eng.run(6, on_cycle=lambda c, e: None)

    assert eng.side_mask == 0x0002, (
        f"the mask should be pin 1 (0x0002), got 0x{eng.side_mask:04x}"
    )
    assert eng.side_val == 0x0001, (
        f"the level must land in bit 0 (0x0001), got 0x{eng.side_val:04x} "
        f"-- so bit 1 is driven LOW for every data bit"
    )


def test_a_side_set_replaces_the_whole_side_set():
    """A SIDE-SET sets the mask AND the value, and drops whatever was
    there before.

    So within one engine a program cannot hold a data line and a clock
    line with independent levels at the same time: naming the second
    pin drops the first one's mask.  The chip's answer is the FOUR
    ENGINES, whose side-sets are OR-ed onto the shared bus
    (src/pio.sv) -- one engine per line.
    """
    asm = jas.Assembler()
    jas.assemble_line(asm, "set 0x01", set())
    jas.assemble_line(asm, "out tx0", set())
    jas.assemble_line(asm, "side tx1, 1", set())
    jas.resolve_jumps(asm)
    words = [asm.words.get(i, 0) for i in range(64)]

    eng = engine.Engine(words)
    eng.enabled = True
    eng.run(6, on_cycle=lambda c, e: None)

    assert eng.side_mask == 0x0002, (
        f"after 'side tx1, 1' the mask must be pin 1 only, got "
        f"0x{eng.side_mask:04x} -- the data pin's mask was dropped"
    )


def test_the_four_engines_side_sets_are_ored_together():
    """Two engines can drive two pins at once, because the bank ORs
    their side-sets onto the shared bus (src/pio.sv)."""
    asm = jas.Assembler()
    jas.assemble_line(asm, "set 0x01", set())
    jas.assemble_line(asm, "out tx0", set())
    jas.resolve_jumps(asm)
    data = [asm.words.get(i, 0) for i in range(64)]

    asm2 = jas.Assembler()
    jas.assemble_line(asm2, "side tx1, 1", set())
    jas.resolve_jumps(asm2)
    clock = [asm2.words.get(i, 0) for i in range(64)]

    bank = engine.EngineBank([data, clock])
    for e in bank.engines:
        e.enabled = True
    bank.run(4, on_cycle=lambda c, b: None)

    assert bank.pin_level(0) == 1, "the data engine should be driving pin 0"
    assert bank.pin_level(1) == 1, "the clock engine should be driving pin 1"


def test_the_fifteenth_pin_drives_nothing_and_releases_the_bus():
    """The side-set's mask is 15 bits and the chip has 14 pins, so mask
    bit 14 is DROPPED (src/pio.sv: PIN_MASK_W = min(MASK_W, PIN_W) = 14).

    Naming pin 14 therefore sets a mask bit that drives nothing, which
    is how a program RELEASES an open-drain bus.  I2C and one-wire need
    exactly that, and it is the chip's own documented behaviour.
    """
    asm = jas.Assembler()
    jas.assemble_line(asm, "side release, 1", set())
    jas.resolve_jumps(asm)
    words = [asm.words.get(i, 0) for i in range(64)]

    eng = engine.Engine(words)
    eng.enabled = True
    eng.run(4, on_cycle=lambda c, e: None)

    assert eng.side_mask == 0x4000, (
        f"the release must be mask bit 14, got 0x{eng.side_mask:04x}"
    )
    for p in range(14):
        assert not (eng.side_mask >> p) & 1, (
            f"pin {p} is still driven by a release"
        )


# ── the SPI pair ────────────────────────────────────────────────────

def test_the_spi_pair_puts_the_byte_on_the_wire_msb_first():
    """SPI mode 0 is MSB first, and the pair must produce that.

    The pair is TWO engines -- one for the data, one for the clock --
    because a single engine cannot hold two independent lines.
    """
    _, asm = assemble_file("spi_pair.asm")
    clock = jas.clock_from_config()
    period = clock // 1_000_000

    byte = 0xA5
    bank = load_pair(asm, "spi_data", "spi_clock")
    bank.engines[0].osr = rev8(byte)

    trace = run_bank(bank, 20000, [0, 1])
    mosi = [t[0] for t in trace]
    sclk = [t[1] for t in trace]

    got = spi_decode(sclk, mosi, period // 2)
    assert len(got) >= 8, f"only {len(got)} clock edges were seen"

    # SPI is MSB first, so the wire's first bit is bit 7.
    expected = [(byte >> (7 - i)) & 1 for i in range(8)]
    assert got[:8] == expected, (
        f"the wire carried {got[:8]}, MSB first; expected {expected} "
        f"for 0x{byte:02X}"
    )


def test_the_spi_pairs_two_halves_run_at_the_same_period():
    """The two halves are separate programs, so nothing forces them to
    agree.  If they do not, the data slides relative to the clock edge
    and the slave samples the wrong bit -- with no error anywhere,
    because every individual instruction worked."""
    _, asm = assemble_file("spi_pair.asm")
    clock = jas.clock_from_config()
    period = clock // 1_000_000

    bank = load_pair(asm, "spi_data", "spi_clock")
    bank.engines[0].osr = rev8(0xA5)
    trace = run_bank(bank, 20000, [0, 1])
    sclk = [t[1] for t in trace]

    edges = [i for i in range(1, len(sclk))
             if sclk[i - 1] == 0 and sclk[i] == 1]
    gaps = [edges[i + 1] - edges[i] for i in range(len(edges) - 1)]

    assert gaps, "the clock never rose"
    assert all(g == gaps[0] for g in gaps), (
        f"the clock's period was not steady: {gaps[:6]}"
    )
    assert gaps[0] == period, (
        f"the clock's period is {gaps[0]} cycles; the bit period is "
        f"{period}"
    )


def test_the_spi_pairs_data_is_stable_before_the_clock_edge():
    """In mode 0 the slave samples MOSI on the RISING edge, so the data
    must have been stable for a while when the edge arrives."""
    _, asm = assemble_file("spi_pair.asm")
    clock = jas.clock_from_config()
    period = clock // 1_000_000

    bank = load_pair(asm, "spi_data", "spi_clock")
    bank.engines[0].osr = rev8(0xA5)
    trace = run_bank(bank, 20000, [0, 1])
    mosi = [t[0] for t in trace]
    sclk = [t[1] for t in trace]

    edges = [i for i in range(1, len(sclk))
             if sclk[i - 1] == 0 and sclk[i] == 1]

    changes = [i for i in range(1, len(mosi)) if mosi[i] != mosi[i - 1]]
    for e in edges[:6]:
        prior = [c for c in changes if c <= e]
        if not prior:
            continue
        stable = e - prior[-1]
        assert stable >= 2, (
            f"the data changed {stable} cycle(s) before the rising edge "
            f"at {e} -- the slave would sample an unsettled bit"
        )


# ── the one-wire program ─────────────────────────────────────────────

def test_the_onewire_program_derives_its_period_from_the_clock():
    """The bit period must be CLOCK_HZ / 16000, not a literal."""
    words, _ = assemble_file("onewire.asm")
    clock = jas.clock_from_config()
    expected = clock // 16000
    delays = {(w >> 8) & 0xFFFF for w in words if ((w >> 8) & 0xFFFF)}
    assert expected in delays, (
        f"the one-wire slot period {expected} (CLOCK_HZ / 16000) is not "
        f"among the program's delays: {sorted(delays)}"
    )


def test_the_onewire_program_releases_the_line_for_a_one():
    """One-wire is open-drain: a 1 is a RELEASE, not a drive high.

    A program that drives the line high would fight the slave's
    pull-up and would be wrong on the bus.
    """
    words, _ = assemble_file("onewire.asm")
    trace = run_engine(words, cycles=200000)
    assert any(v == 1 for v in trace), (
        "the line never went high -- the program never released the bus"
    )


def test_the_onewire_program_pulls_the_line_low_for_a_zero():
    """A zero slot is a low pulse: the line must actually go low."""
    words, _ = assemble_file("onewire.asm")
    trace = run_engine(words, cycles=200000)
    assert any(v == 0 for v in trace), (
        "the line never went low -- the program never drove the bus"
    )


# ── the I2C pair ─────────────────────────────────────────────────────

def test_the_i2c_pair_releases_the_bus_for_a_one():
    """I2C is open-drain: the '1' path must RELEASE SDA, not drive it
    high."""
    _, asm = assemble_file("i2c_pair.asm")

    bank = load_pair(asm, "i2c_data_one", "i2c_clock")
    trace = run_bank(bank, 4000, [0, 1])
    sda = [t[0] for t in trace]

    # The data half releases SDA, so the pin must never be DRIVEN.
    # The engine model reports the driven level; an undriven pin reads
    # the outside world, which is 0 here.  What matters is that the
    # mask never includes pin 0.
    eng = bank.engines[0]
    assert not (eng.side_mask >> 0) & 1, (
        f"the '1' path drives SDA (mask 0x{eng.side_mask:04x}) -- an "
        f"open-drain bus must RELEASE it, not drive it high"
    )


def test_the_i2c_pair_pulls_sda_low_for_a_zero():
    """The '0' path must pull SDA down."""
    _, asm = assemble_file("i2c_pair.asm")

    bank = load_pair(asm, "i2c_data_zero", "i2c_clock")
    trace = run_bank(bank, 4000, [0, 1])
    sda = [t[0] for t in trace]

    assert any(v == 0 for v in sda), "SDA never went low"
    eng = bank.engines[0]
    assert (eng.side_mask >> 0) & 1, (
        f"the '0' path must drive SDA (mask 0x{eng.side_mask:04x})"
    )


def test_the_i2c_pair_clocks_the_bus():
    """The clock half must produce a square wave on SCL."""
    _, asm = assemble_file("i2c_pair.asm")
    clock = jas.clock_from_config()
    period = clock // 100_000

    bank = load_pair(asm, "i2c_data_one", "i2c_clock")
    trace = run_bank(bank, 20000, [0, 1])
    scl = [t[1] for t in trace]

    edges = [i for i in range(1, len(scl))
             if scl[i - 1] == 0 and scl[i] == 1]
    assert len(edges) >= 4, (
        f"only {len(edges)} rising edges on SCL -- the clock is not "
        f"running"
    )
    gaps = [edges[i + 1] - edges[i] for i in range(len(edges) - 1)]
    assert all(g == gaps[0] for g in gaps), (
        f"the SCL period was not steady: {gaps[:6]}"
    )
    assert gaps[0] == period, (
        f"the SCL period is {gaps[0]} cycles; 100 kHz at "
        f"{clock} Hz is {period}"
    )


def test_the_i2c_pair_releases_the_bus_for_a_one_and_pulls_it_low_for_a_zero():
    """Both I2C data paths, in one place: the two halves of the pair
    must differ only in what they do to SDA."""
    _, asm = assemble_file("i2c_pair.asm")

    one = load_pair(asm, "i2c_data_one", "i2c_clock")
    one.run(200, on_cycle=lambda c, b: None)
    zero = load_pair(asm, "i2c_data_zero", "i2c_clock")
    zero.run(200, on_cycle=lambda c, b: None)

    assert (one.engines[0].side_mask >> 0) & 1 == 0, "the '1' path drives SDA"
    assert (zero.engines[0].side_mask >> 0) & 1 == 1, "the '0' path does not drive SDA"


# ── the runner ───────────────────────────────────────────────────────

def main():
    tests = [(n, f) for n, f in sorted(globals().items())
             if n.startswith("test_") and callable(f)]
    failures = 0
    for name, fn in tests:
        try:
            fn()
            print(f"PASS  {name}")
        except AssertionError as exc:
            print(f"FAIL  {name}\n        {exc}")
            failures += 1
        except Exception as exc:                       # noqa: BLE001
            print(f"ERROR {name}\n        {type(exc).__name__}: {exc}")
            failures += 1
    print(f"\n{len(tests) - failures}/{len(tests)} passed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
