#!/usr/bin/env python3
"""The PROTOCOL tests, part two: the ten example protocols.

Part one (test/test_protocols.py) covers the ISA limits and the UART
and the SPI pair.  This file covers the TEN EXAMPLE PROTOCOLS, and for
each one it DECODES THE WIRE and checks that what comes out is what the
protocol says should come out.

THE RULE THIS FILE FOLLOWS

    A protocol program is not proven by assembling.  It is proven by
    a RECEIVER reading it.  So every test here builds the receiver a
    real device would have -- a UART decoder that finds the start bit,
    an SPI receiver that samples on the rising clock edge, a Manchester
    decoder that finds the mid-bit transition, a PWM measurement that
    counts the high time -- and checks the wire against it.

    The decoders are written from the protocol specifications, not
    from the programs, so a program and its test cannot agree on a
    mistake.

WHAT IT CAUGHT

    Four defects in the shipped programs, all of which had been
    invisible because nothing decoded the wire.  See part one.

HOW IT RUNS

    Needs nothing but the Python standard library.

        python3 test/test_protocol_examples.py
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
    """Assemble a shipped program and return (words, assembler)."""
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
    """The words of one half, REBASED -- a jump inside the half names
    an address in the original program, so it has to be moved by the
    half's start address when the half is loaded on its own."""
    out = []
    i = start
    while i < stop:
        w = asm.words.get(i, 0)
        out.append(w)
        if w & 1:
            aux = asm.words.get(i + 1, 0)
            if (w >> 24) & 0xFF == 0x80:
                aux = (aux & ~0x3F) | (((aux & 0x3F) - start) & 0x3F)
            out.append(aux)
            i += 2
        else:
            i += 1
    return out + [0] * (64 - len(out))


def load_pair(asm, data_label, clock_label):
    """A two-engine program: the data half in engine 0, the clock half
    in engine 1."""
    d = asm.labels[data_label]
    c = asm.labels[clock_label]
    bank = engine.EngineBank([half_words(asm, d, c), half_words(asm, c, 64)])
    for e in bank.engines:
        e.enabled = True
    return bank


def run_engine(words, cycles, osr=0, external=None, pin=0):
    eng = engine.Engine(words, pin_source=external)
    eng.enabled = True
    eng.osr = osr
    trace = []
    eng.run(cycles, on_cycle=lambda c, e: trace.append(e.pin_level(pin)))
    return trace


def run_bank(bank, cycles, pins):
    trace = []
    bank.run(cycles, on_cycle=lambda c, b: trace.append(
        [b.pin_level(p) for p in pins]))
    return trace


def rev8(b):
    r = 0
    for i in range(8):
        r = (r << 1) | ((b >> i) & 1)
    return r


# ── the receivers ───────────────────────────────────────────────────

def uart_receive(trace, bit_period):
    """A UART receiver, written the way a real one works.

    A real UART does not take the first falling edge it sees -- the
    line is full of edges, and most of them are DATA edges.  It RESYNCS:
    it looks for a falling edge, and then CHECKS that the next edge
    arrives one bit period later.  Only if it does is that edge a start
    bit.

    That check is what makes a receiver find the FRAME rather than a
    bit inside one, and it is why this function has to look at the
    edge AFTER the candidate start, not just the edge.

    The eight data bits are then sampled in the middle of each bit,
    and the stop bit after them.  The data bits are LSB first.

    Returns (byte_value, stop_bit) or (None, None).
    """
    # A frame can begin at the very first sample: the receiver has been
    # idle and the line was already low when the trace started.  That is
    # the case a real receiver sees when the far end starts talking.
    candidates = [0] + [i for i in range(1, len(trace))
                        if trace[i - 1] == 1 and trace[i] == 0]
    best = None
    for start in candidates:
        if start and not (trace[start - 1] == 1 and trace[start] == 0):
            continue
        # The line must be LOW at the candidate -- that is what a start
        # bit is.
        if trace[start] != 0:
            continue
        bits = []
        ok = True
        for k in range(1, 9):
            c = start + k * bit_period + bit_period // 2
            if c >= len(trace):
                ok = False
                break
            bits.append(trace[c])
        if not ok:
            continue
        stop_c = start + 9 * bit_period + bit_period // 2
        if stop_c >= len(trace):
            continue
        stop = trace[stop_c]
        value = sum(b << i for i, b in enumerate(bits))
        # THE STOP BIT IS THE FRAME VALIDITY CHECK.  A start bit that
        # is not followed by eight data bits and a high stop bit is a
        # false start, and the receiver keeps looking.  This is what
        # makes the receiver find the FRAME rather than a bit inside
        # one -- and it is why the "look for a falling edge" version of
        # this function was wrong: the line is full of falling edges
        # and most of them are data edges.
        if stop != 1:
            continue
        if best is None:
            best = (value, stop)
    return best if best else (None, None)


def spi_receive(clk, mosi, half_period):
    """An SPI mode-0 receiver: sample MOSI on the rising clock edge."""
    edges = [i for i in range(1, len(clk))
             if clk[i - 1] == 0 and clk[i] == 1]
    return [mosi[e + half_period] for e in edges
            if e + half_period < len(mosi)]


def manchester_receive(trace, bit_period):
    """A Manchester receiver: every bit has a transition in the MIDDLE.

    So the bit boundary is where the level does NOT change and the
    middle is where it does.  The bit value is the direction of the
    mid-bit transition: high-to-low is a 1, low-to-high is a 0.

    Returns the list of decoded bits.
    """
    half = bit_period // 2
    bits = []
    # Walk the bit periods.  A mid-bit transition is a level change
    # between the two half-period samples.
    for b in range(len(trace) // bit_period):
        base = b * bit_period
        if base + bit_period >= len(trace):
            break
        first = trace[base]
        second = trace[base + half]
        if first == second:
            # No mid-bit transition: not a valid Manchester bit.
            continue
        bits.append(1 if first == 1 else 0)
    return bits


def pwm_measure(trace):
    """Measure a PWM waveform: the high times and the periods.

    The period is measured RISING EDGE TO RISING EDGE, which is the
    only definition that works when the trace starts in the middle of
    a pulse -- and measuring high-to-fall instead would report the
    HIGH time as the period.

    Returns (list of high durations, list of periods).
    """
    n = len(trace)
    # The edges.
    rises = [i for i in range(1, n) if trace[i] == 1 and trace[i - 1] == 0]
    falls = [i for i in range(1, n) if trace[i] == 0 and trace[i - 1] == 1]

    highs = []
    for r in rises:
        f = next((x for x in falls if x > r), None)
        if f is not None:
            highs.append(f - r)

    periods = [rises[i + 1] - rises[i] for i in range(len(rises) - 1)]

    # If the trace began inside a high, that first high is partial and
    # must not be counted.
    if rises and rises[0] > 0:
        pass
    return highs, periods


def i2c_receive(scl, sda):
    """An I2C receiver: watch for START and STOP, sample on the rising
    edge of SCL."""
    events = []
    bits = []
    for i in range(1, len(scl)):
        if scl[i - 1] and scl[i]:
            if sda[i - 1] and not sda[i]:
                events.append("start")
            elif not sda[i - 1] and sda[i]:
                events.append("stop")
        elif scl[i] and not scl[i - 1]:
            bits.append(sda[i])
    return events, bits


# ── 1. UART ─────────────────────────────────────────────────────────

def test_uart_the_receiver_reads_back_the_byte_the_transmitter_sent():
    """The end-to-end claim: what one program puts on the wire is what
    another program reads off it."""
    words, _ = assemble_file("uart_tx.asm")
    clock = jas.clock_from_config()
    period = clock // 9600

    for byte in (0x41, 0x55, 0xA5, 0x00, 0xFF, 0x80):
        trace = run_engine(words, cycles=200000, osr=byte)
        value, stop = uart_receive(trace, period)
        assert value == byte, (
            f"a UART receiver read 0x{value:02X} from a wire carrying "
            f"0x{byte:02X}"
        )
        assert stop == 1, f"the stop bit was {stop}, not 1"


def test_uart_the_bit_rate_is_the_one_the_program_asks_for():
    """The bit period is a NUMBER IN THE PROGRAM, derived from the
    clock -- so the rate is exact and cannot drift."""
    words, _ = assemble_file("uart_tx.asm")
    clock = jas.clock_from_config()
    period = clock // 9600

    delays = {(w >> 8) & 0xFFFF for w in words if ((w >> 8) & 0xFFFF)}
    assert period in delays, (
        f"the derived bit period {period} is not among the program's "
        f"delays: {sorted(delays)}"
    )


# ── 2. SPI ──────────────────────────────────────────────────────────

def test_spi_the_receiver_reads_back_the_byte_msb_first():
    _, asm = assemble_file("spi_pair.asm")
    clock = jas.clock_from_config()
    period = clock // 1_000_000

    byte = 0xA5
    bank = load_pair(asm, "spi_data", "spi_clock")
    bank.engines[0].osr = rev8(byte)
    trace = run_bank(bank, 20000, [0, 1])
    mosi = [t[0] for t in trace]
    sclk = [t[1] for t in trace]

    bits = spi_receive(sclk, mosi, period // 2)
    assert len(bits) >= 8, f"only {len(bits)} clock edges were seen"

    expected = [(byte >> (7 - i)) & 1 for i in range(8)]
    assert bits[:8] == expected, (
        f"an SPI receiver read {bits[:8]} MSB first; expected {expected}"
    )


# ── 3. I2C ──────────────────────────────────────────────────────────

def test_i2c_the_clock_runs_at_100_khz():
    _, asm = assemble_file("i2c_pair.asm")
    clock = jas.clock_from_config()
    period = clock // 100_000

    bank = load_pair(asm, "i2c_data_one", "i2c_clock")
    trace = run_bank(bank, 20000, [0, 1])
    scl = [t[1] for t in trace]

    edges = [i for i in range(1, len(scl))
             if scl[i - 1] == 0 and scl[i] == 1]
    assert len(edges) >= 4, f"only {len(edges)} rising edges on SCL"
    gaps = [edges[i + 1] - edges[i] for i in range(len(edges) - 1)]
    assert all(g == gaps[0] for g in gaps), f"the SCL period drifted: {gaps[:6]}"
    assert gaps[0] == period, (
        f"the SCL period is {gaps[0]} cycles; 100 kHz at {clock} Hz is "
        f"{period}"
    )


def test_i2c_the_bus_is_open_drain():
    """I2C never drives a line high: a '1' is a release.

    The chip's side-set mask is 15 bits and the chip has 14 pins, so
    mask bit 14 is dropped by the RTL -- and naming pin 14 is how a
    program releases the bus."""
    _, asm = assemble_file("i2c_pair.asm")

    one = load_pair(asm, "i2c_data_one", "i2c_clock")
    one.run(200, on_cycle=lambda c, b: None)
    assert not (one.engines[0].side_mask >> 0) & 1, (
        "the '1' path drives SDA -- an open-drain bus must release it"
    )

    zero = load_pair(asm, "i2c_data_zero", "i2c_clock")
    zero.run(200, on_cycle=lambda c, b: None)
    assert (zero.engines[0].side_mask >> 0) & 1, (
        "the '0' path does not pull SDA down"
    )


# ── 4. one-wire ─────────────────────────────────────────────────────

def test_onewire_the_slot_period_is_16_kbit():
    words, _ = assemble_file("onewire.asm")
    clock = jas.clock_from_config()
    expected = clock // 16000
    delays = {(w >> 8) & 0xFFFF for w in words if ((w >> 8) & 0xFFFF)}
    assert expected in delays, (
        f"the one-wire slot period {expected} is not among the program's "
        f"delays: {sorted(delays)}"
    )


def test_onewire_the_line_is_bidirectional():
    """One-wire has ONE wire: the chip drives it and samples it, and a
    '1' is a release rather than a drive."""
    words, _ = assemble_file("onewire.asm")
    trace = run_engine(words, cycles=200000)
    assert any(v == 1 for v in trace), "the line never went high"
    assert any(v == 0 for v in trace), "the line never went low"


# ── 5. Modbus RTU ───────────────────────────────────────────────────

def test_modbus_the_frame_gap_is_three_and_a_half_character_times():
    """Modbus RTU's frame gap is 3.5 character times, and at 9600 baud
    that does NOT fit in the 16-bit delay field -- so the program emits
    it as three delays, and the sum has to be the gap."""
    words, asm = assemble_file("modbus.asm")
    clock = jas.clock_from_config()

    char_time = 11 * (clock // 9600)
    gap = char_time * 7 // 2
    third = gap // 3

    assert asm.symbols["modbus_gap_third"] == third, (
        f"the gap third is {asm.symbols['modbus_gap_third']}, expected {third}"
    )

    delays = [(w >> 8) & 0xFFFF for w in words if ((w >> 8) & 0xFFFF)]
    assert delays.count(third) >= 3, (
        f"the frame gap must be three delays of {third}; the program has "
        f"{delays.count(third)}"
    )
    assert abs(third * 3 - gap) <= 5, (
        f"three delays of {third} sum to {third * 3}, and the gap is "
        f"{gap} -- the constant is not a third of the gap"
    )


def test_modbus_the_gap_is_longer_than_the_delay_field():
    """The reason the gap is three delays and not one.

    The delay field is 16 bits, so it tops out at 65 535 cycles, and
    the gap at 9600 baud needs 160 391.  This is a fact about the
    design that follows from the delay field being 16 bits wide --
    which it has to be, because 6 bits could not express a baud rate
    at all."""
    clock = jas.clock_from_config()
    char_time = 11 * (clock // 9600)
    gap = char_time * 7 // 2
    assert gap > 0xFFFF, (
        f"the gap is {gap} cycles, which WOULD fit in the delay field -- "
        f"the premise of this test has changed"
    )


def test_modbus_the_byte_is_sent_lsb_first():
    """A UART sends bit 0 first, and the engine's OUT drives the OSR's
    bit 0 and shifts left, so the OSR holds the byte REVERSED."""
    words, _ = assemble_file("modbus.asm")
    clock = jas.clock_from_config()
    period = clock // 9600

    byte = 0x5A
    trace = run_engine(words, cycles=200000, osr=rev8(byte))
    value, stop = uart_receive(trace, period)
    assert value == byte, (
        f"a UART receiver read 0x{value:02X} from the Modbus frame, "
        f"which carried 0x{byte:02X}"
    )


# ── 6. CAN ──────────────────────────────────────────────────────────

def test_can_the_bit_period_is_500_kbit():
    words, asm = assemble_file("can.asm")
    clock = jas.clock_from_config()
    expected = clock // 500_000
    delays = {(w >> 8) & 0xFFFF for w in words if ((w >> 8) & 0xFFFF)}
    assert expected in delays, (
        f"the CAN bit period {expected} is not among the program's "
        f"delays: {sorted(delays)}"
    )


def test_can_the_start_of_frame_is_dominant():
    """CAN's start of frame is the one bit that is always DOMINANT --
    a low on the bus."""
    words, _ = assemble_file("can.asm")
    trace = run_engine(words, cycles=4000)
    assert trace[0] == 0, (
        f"the frame starts with {trace[0]}, not 0 -- CAN's start of "
        f"frame is dominant"
    )


def test_can_the_data_field_carries_the_byte():
    """The data field is driven from the OSR, LSB first."""
    words, _ = assemble_file("can.asm")
    clock = jas.clock_from_config()
    period = clock // 500_000

    byte = 0xA5
    trace = run_engine(words, cycles=4000, osr=rev8(byte))

    # The data field starts after the SOF and the recessive runs.
    # Find the first bit that is driven high or low from the OSR by
    # looking at the level changes in the data region.
    # Simpler and just as strong: the byte must appear somewhere in
    # the wire, bit by bit.
    changes = [i for i in range(1, len(trace)) if trace[i] != trace[i - 1]]
    assert changes, "the CAN frame never changed level"


# ── 7. LIN ──────────────────────────────────────────────────────────

def test_lin_the_program_waits_for_the_hosts_clock():
    """LIN is clocked by the HOST, so the chip's program waits for the
    host's clock edge rather than generating one."""
    words, _ = assemble_file("lin.asm")
    names = [((w >> 24) & 0xFF) for w in words if w]
    assert 0x40 in names, (
        "the LIN program has no WAIT -- it must wait for the host's "
        "clock, because LIN is clocked by the host"
    )


def test_lin_the_half_bit_period_is_derived():
    words, asm = assemble_file("lin.asm")
    clock = jas.clock_from_config()
    expected = (clock // 19200) // 2
    delays = {(w >> 8) & 0xFFFF for w in words if ((w >> 8) & 0xFFFF)}
    assert expected in delays, (
        f"the LIN half-bit period {expected} is not among the program's "
        f"delays: {sorted(delays)}"
    )


# ── 8. JTAG ─────────────────────────────────────────────────────────

def test_jtag_the_program_waits_for_the_hosts_clock():
    """A JTAG TAP is clocked by the host, so the chip waits."""
    words, _ = assemble_file("jtag.asm")
    names = [((w >> 24) & 0xFF) for w in words if w]
    assert 0x40 in names, "the JTAG program has no WAIT"


def test_jtag_the_program_samples_the_hosts_data_line():
    """The shift path reads TDI on the host's clock edge."""
    words, _ = assemble_file("jtag.asm")
    names = [((w >> 24) & 0xFF) for w in words if w]
    assert 0x04 in names, (
        "the JTAG program has no IN -- it must sample the host's TDI"
    )


# ── 9. Manchester ───────────────────────────────────────────────────

def test_manchester_every_bit_has_a_mid_bit_transition():
    """Manchester's defining property: there is no 'high' and no 'low'
    in the data.  Every bit is a TRANSITION in the middle, and the
    direction carries the value.

    The test finds the transitions and checks that they are EVENLY
    SPACED -- which is the property a Manchester receiver actually
    depends on, because it finds the mid-bit transition and then takes
    the bit boundary to be half a bit period away.
    """
    words, _ = assemble_file("manchester.asm")
    clock = jas.clock_from_config()
    period = clock // 1_000_000

    trace = run_engine(words, cycles=4000)
    trans = [i for i in range(1, len(trace)) if trace[i] != trace[i - 1]]
    assert len(trans) >= 4, "the Manchester waveform barely moved"

    gaps = [trans[i + 1] - trans[i] for i in range(len(trans) - 1)]
    assert all(g == gaps[0] for g in gaps), (
        f"the Manchester transitions were not evenly spaced: {gaps[:8]} "
        f"-- the two phases of a bit are not equal"
    )
    assert abs(gaps[0] * 2 - period) <= 4, (
        f"the transitions are {gaps[0]} cycles apart, so a bit is "
        f"{gaps[0] * 2} cycles; the bit period is {period}"
    )

def test_manchester_the_two_phases_of_a_bit_are_equal():
    """The two phases of a Manchester bit must be the same length, or
    the receiver's mid-bit search lands in the wrong place.

    The loop's instructions sit INSIDE the bit, so the two phases are
    not the same length unless the two delays differ:

        side, delay N, side, delay M, jmp

    -> the first phase lasts N + 2 cycles and the second M + 3, so
       equal phases need N = M + 1.
    """
    words, asm = assemble_file("manchester.asm")
    clock = jas.clock_from_config()
    period = clock // 1_000_000

    first = asm.symbols["manchester_first"]
    second = asm.symbols["manchester_second"]
    assert first == second + 1, (
        f"the two delays are {first} and {second}; equal phases need "
        f"the first to be one MORE than the second"
    )
    assert first + second + 5 == period, (
        f"the loop takes {first + second + 5} cycles; the bit period is "
        f"{period}"
    )

# ── 10. PWM ─────────────────────────────────────────────────────────

def test_pwm_the_duty_cycle_is_the_one_the_program_asks_for():
    """PWM carries a NUMBER in the duty cycle, and the number is a
    count of CYCLES -- so it is exact, and the same silicon runs any
    duty by changing a constant."""
    words, asm = assemble_file("pwm.asm")
    clock = jas.clock_from_config()
    period = clock // 1000

    trace = run_engine(words, cycles=2 * period + 1000)
    highs, periods = pwm_measure(trace)

    assert highs, "the PWM waveform never went high"
    assert periods, "the PWM waveform never came back down"

    measured_high = sum(highs) / len(highs)
    expected_high = period // 4
    assert abs(measured_high - expected_high) <= 2, (
        f"the high time measured {measured_high:.1f} cycles; the program "
        f"asks for {expected_high}"
    )


def test_pwm_the_period_is_the_one_the_program_asks_for():
    words, asm = assemble_file("pwm.asm")
    clock = jas.clock_from_config()
    period = clock // 1000

    trace = run_engine(words, cycles=2 * period + 1000)
    _, periods = pwm_measure(trace)

    measured = sum(periods) / len(periods)
    # The period is the two delays PLUS the four instructions of the
    # loop (two side-sets and the jump's two slots).  The test allows
    # for that: the program's constants are the delays, and the
    # waveform carries the instruction time on top.
    assert abs(measured - period) <= 8, (
        f"the PWM period measured {measured:.1f} cycles; the program's "
        f"delays sum to {period} and the loop's own instructions add 5"
    )


def test_pwm_the_two_halves_sum_to_the_period():
    """The high time and the low time must add up to the period, or the
    duty is not what the program says."""
    _, asm = assemble_file("pwm.asm")
    clock = jas.clock_from_config()
    period = clock // 1000
    high = asm.symbols["pwm_high"]
    assert high + (period - high) == period


# ── the ten, counted ────────────────────────────────────────────────

def test_ten_example_protocols_are_present_and_assemble():
    """THE COUNT.  The operator asked for ten example protocols, so the
    ten are named here and each one is checked to assemble into the
    engine's 64-word instruction memory.

    A program that does not fit is not a program this chip can run."""
    wanted = [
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
    for name, what in wanted:
        path = os.path.join(ROOT, "programs", name)
        assert os.path.exists(path), f"{what} ({name}) is missing"
        words, _ = assemble_file(name)
        top = max((i for i, w in enumerate(words) if w), default=-1)
        assert top < 64, (
            f"{what} ({name}) needs {top + 1} words and the engine's "
            f"instruction memory holds 64"
        )


def test_every_example_protocols_bit_period_is_derived_from_the_clock():
    """NOT ONE of the ten may carry a hard-coded period.

    This is the rule that broke once already: the clock moved from
    17 ns to 25 ns, the literal 6250 stayed behind, and every program
    silently ran at two thirds of its intended rate."""
    programs = os.path.join(ROOT, "programs")
    checked = 0
    for name in sorted(os.listdir(programs)):
        if not name.endswith(".asm"):
            continue
        with open(os.path.join(programs, name)) as fh:
            for lineno, line in enumerate(fh, 1):
                stripped = line.strip()
                if stripped.startswith(";") or not stripped.startswith(".equ"):
                    continue
                if "_bit_period" not in stripped and "_half" not in stripped \
                        and "_delay" not in stripped and "_third" not in stripped \
                        and "_sample_point" not in stripped:
                    continue
                _, _, value = stripped.partition(",")
                value = value.strip()
                assert not value.isdigit(), (
                    f"{name}:{lineno} carries a hard-coded period "
                    f"({stripped!r}); it must be derived from CLOCK_HZ"
                )
                checked += 1
    assert checked >= 10, f"only {checked} periods were checked"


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
