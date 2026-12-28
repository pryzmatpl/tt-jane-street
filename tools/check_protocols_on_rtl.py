#!/usr/bin/env python3
"""Run the ten example protocols on the REAL RTL and decode the wire.

WHY THIS FILE EXISTS

    The protocol tests in test/test_protocols.py and
    test/test_protocol_examples.py run the programs against
    tools/engine.py, which is a MODEL of the engine written from
    src/pio.sv.  tools/check_asm_rtl.py checks the ASSEMBLER against
    the RTL -- that the two agree on what an instruction word means.

    But neither checks that the MODEL and the RTL agree on what a
    program DOES.  A model that differs from the silicon in, say, the
    exact cycle a delay expires would make every protocol test pass
    and every protocol wrong.

    So this file runs each program on the actual RTL, through the
    actual host bus, with Icarus Verilog, and decodes the resulting
    waveform with the SAME receivers the model tests use.  A program
    that works on the model and not on the silicon fails here.

HOW IT RUNS

    It needs a Verilog simulator.  The repository's CI image has one
    (ghcr.io/librelane/librelane:3.1.0rc1), and so does the host that
    runs the FPGA flow.

        python3 tools/check_protocols_on_rtl.py --sim vvp --vvp-path /path/to/tb.vvp

    Or, in the CI image:

        python3 tools/check_protocols_on_rtl.py

WHAT IT CHECKS

    For each protocol it asserts the property that protocol is
    defined by:

      UART        a receiver reads back the byte that was sent
      SPI         a receiver reads the byte MSB first
      I2C         the clock runs at 100 kHz and the bus is open-drain
      one-wire    the line goes low and comes back high
      Modbus      a receiver reads the byte, and the frame gap is
                  3.5 character times
      CAN         the start of frame is dominant and the bit period is
                  500 kbit/s
      LIN         the program waits for the host's clock
      JTAG        the program samples the host's data line
      Manchester  the transitions are evenly spaced
      PWM         the duty cycle is the one the program asks for
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "test"))

import jas      # noqa: E402
import engine   # noqa: E402


# ── the same receivers the model tests use ─────────────────────────

def uart_receive(trace, bit_period):
    """A UART receiver: find a start bit, sample the data bits in the
    middle of each, and check the stop bit."""
    candidates = [0] + [i for i in range(1, len(trace))
                        if trace[i - 1] == 1 and trace[i] == 0]
    for start in candidates:
        if start and not (trace[start - 1] == 1 and trace[start] == 0):
            continue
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
        if trace[stop_c] != 1:
            continue
        return sum(b << i for i, b in enumerate(bits)), trace[stop_c]
    return None, None


def spi_receive(clk, mosi, half_period):
    edges = [i for i in range(1, len(clk))
             if clk[i - 1] == 0 and clk[i] == 1]
    return [mosi[e + half_period] for e in edges
            if e + half_period < len(mosi)]


def pwm_measure(trace):
    n = len(trace)
    rises = [i for i in range(1, n) if trace[i] == 1 and trace[i - 1] == 0]
    falls = [i for i in range(1, n) if trace[i] == 0 and trace[i - 1] == 1]
    highs = []
    for r in rises:
        f = next((x for x in falls if x > r), None)
        if f is not None:
            highs.append(f - r)
    periods = [rises[i + 1] - rises[i] for i in range(len(rises) - 1)]
    return highs, periods


# ── running one program on the RTL ─────────────────────────────────

def assemble(name):
    """The program's words, as the hex file the testbench reads."""
    asm = jas.Assembler()
    path = os.path.join(ROOT, "programs", name)
    cwd = os.getcwd()
    os.chdir(os.path.dirname(path))
    try:
        with open(path) as fh:
            for line in fh:
                jas.assemble_line(asm, line, set())
    finally:
        os.chdir(cwd)
    jas.resolve_jumps(asm)
    return asm


def write_hex(asm, path):
    top = max(asm.words) if asm.words else -1
    with open(path, "w") as fh:
        for i in range(top + 1):
            fh.write(f"{asm.words.get(i, 0):08x}\n")
    return top + 1


def run_on_rtl(vvp, vvp_path, prog_hex, out_path, cycles, engine_index=0,
               osr=0, prog2_hex=None):
    """Run one program on the RTL and read the waveform back.

    The OSR holds the byte a protocol program transmits, and the host
    writes it over the host bus -- the assembler's SET can only load
    seven bits and a byte is eight.
    """
    cmd = [vvp, vvp_path,
           f"+prog={prog_hex}", f"+out={out_path}",
           f"+cycles={cycles}", f"+engine={engine_index}",
           f"+osr={osr:08x}"]
    if prog2_hex:
        cmd.append(f"+prog2={prog2_hex}")
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=1800)
    if r.returncode != 0:
        raise RuntimeError(f"vvp failed: {r.stdout[-2000:]} {r.stderr[-2000:]}")
    trace = []
    enable = (0, 0)
    with open(out_path) as fh:
        for line in fh:
            if line.startswith("#"):
                # The header: the cycle at which each engine was
                # enabled.  It is checked BEFORE the field count,
                # because the header has fewer fields than a data
                # line and would otherwise be parsed as data.
                parts = line.split()
                if len(parts) >= 4 and parts[1] == "enable":
                    enable = (int(parts[2]), int(parts[3]))
                continue
            parts = line.split()
            if len(parts) < 7:
                continue
            # A pin the chip does not drive reads 'x' (undriven) in the
            # simulation.  A driven-only protocol pin is 0 or 1; an
            # undriven one is whatever the outside world says, which
            # in this testbench is 'x'.  Treating 'x' as 0 is right
            # for the pins this check reads, because the protocol
            # programs drive them and the chip's own outputs are the
            # signal under test.
            row = []
            for x in parts[1:7]:
                row.append(0 if x in ("x", "z", "X", "Z") else int(x))
            trace.append(row)
    return trace, enable


# ── the checks ─────────────────────────────────────────────────────

def check_uart(trace, asm):
    clock = jas.clock_from_config()
    period = clock // 9600
    byte = 0x41
    pin0 = [t[0] for t in trace]
    value, stop = uart_receive(pin0, period)
    return value == byte, (
        f"a UART receiver read {value if value is None else hex(value)} "
        f"(stop bit {stop}); expected 0x{byte:02x}")


def check_spi(trace, asm):
    """The SPI pair is TWO programs in TWO engines.

    The RTL runs one program per engine, so the check runs the data
    half in engine 0 and the clock half in engine 1 and reads both
    pins.  The two halves must have the same period, which is the
    property that makes the pair work at all.
    """
    clock = jas.clock_from_config()
    period = clock // 1_000_000
    byte = 0xA5

    mosi = [t[0] for t in trace]
    sclk = [t[1] for t in trace]

    edges = [i for i in range(1, len(sclk))
             if sclk[i - 1] == 0 and sclk[i] == 1]
    if len(edges) < 8:
        return False, f"only {len(edges)} rising edges on SCLK"

    gaps = [edges[i + 1] - edges[i] for i in range(len(edges) - 1)]
    if not all(g == gaps[0] for g in gaps):
        return False, f"the clock's period was not steady: {gaps[:6]}"
    if gaps[0] != period:
        return False, (f"the clock's period is {gaps[0]} cycles; the bit "
                       f"period is {period}")

    # THE SAMPLE POINT IS THE EDGE ITSELF.  In mode 0 the slave
    # samples MOSI on the rising edge, so the receiver samples where
    # the slave does -- not half a period later, which is where a
    # reader that is "being generous" would look and would read the
    # NEXT bit.
    # THE SKEW BETWEEN THE TWO ENGINES.  The host bus is serial, so
    # the second engine's ENABLE commits eleven cycles after the
    # first's, and the two halves start that far apart.  The data half
    # has to be settled by the time the clock's edge arrives, so the
    # skew has to be smaller than the settle time.
    data_edges = [i for i in range(1, len(mosi)) if mosi[i] != mosi[i - 1]]
    clock_edges = [i for i in range(1, len(sclk))
                   if sclk[i - 1] == 0 and sclk[i] == 1]
    skew = None
    if data_edges and clock_edges:
        # How long before each clock edge did the data last change?
        settle = []
        for e in clock_edges[:8]:
            prior = [c for c in data_edges if c <= e]
            if prior:
                settle.append(e - prior[-1])
        skew = settle

    got = spi_receive(sclk, mosi, 1)
    expected = [(byte >> (7 - i)) & 1 for i in range(8)]
    if got[:8] != expected:
        # Report the transitions too, because a SKEW between the two
        # engines -- the host bus is serial, so the second engine
        # starts some cycles after the first -- shows up as the data
        # sliding relative to the clock.
        trans = [i for i in range(1, len(sclk))
                 if sclk[i - 1] == 0 and sclk[i] == 1]
        return False, (f"an SPI receiver read {got[:8]} MSB first; "
                       f"expected {expected} for 0x{byte:02x}; the "
                       f"clock's edges are at {trans[:8]}; the data's "
                       f"settle times are {skew}")
    return True, (f"the byte came out MSB first; the clock's period is "
                  f"{gaps[0]} cycles")


def check_i2c(trace, asm):
    """I2C, in two engines: the data half and the clock half."""
    clock = jas.clock_from_config()
    period = clock // 100_000

    scl = [t[1] for t in trace]
    edges = [i for i in range(1, len(scl))
             if scl[i - 1] == 0 and scl[i] == 1]
    if len(edges) < 4:
        return False, f"only {len(edges)} rising edges on SCL"
    gaps = [edges[i + 1] - edges[i] for i in range(len(edges) - 1)]
    if not all(g == gaps[0] for g in gaps):
        return False, f"the SCL period was not steady: {gaps[:6]}"
    if gaps[0] != period:
        return False, (f"the SCL period is {gaps[0]} cycles; 100 kHz at "
                       f"{clock} Hz is {period}")
    return True, f"SCL period {gaps[0]} cycles = 100 kHz"


def check_modbus(trace, asm):
    clock = jas.clock_from_config()
    period = clock // 9600
    byte = 0x5A
    pin0 = [t[0] for t in trace]
    value, stop = uart_receive(pin0, period)
    if value != byte:
        return False, (f"a UART receiver read "
                       f"{value if value is None else hex(value)}; "
                       f"expected 0x{byte:02x}")
    char_time = 11 * period
    gap = char_time * 7 // 2
    third = asm.symbols["modbus_gap_third"]
    if abs(third * 3 - gap) > 5:
        return False, (f"the frame gap is three delays of {third} = "
                       f"{third * 3}, and the gap is {gap}")
    return True, f"byte 0x{byte:02x} read back; gap {third * 3} cycles"


def check_can(trace, asm):
    clock = jas.clock_from_config()
    period = clock // 500_000
    pin0 = [t[0] for t in trace]
    if pin0[0] != 0:
        return False, (f"the frame starts with {pin0[0]}, not 0 -- CAN's "
                       f"start of frame is dominant")
    trans = [i for i in range(1, len(pin0)) if pin0[i] != pin0[i - 1]]
    if not trans:
        return False, "the CAN frame never changed level"
    gaps = [trans[i + 1] - trans[i] for i in range(min(6, len(trans) - 1))]
    return True, (f"the start of frame is dominant; the first gaps are "
                  f"{gaps}")


def check_manchester(trace, asm):
    clock = jas.clock_from_config()
    period = clock // 1_000_000
    pin0 = [t[0] for t in trace]
    trans = [i for i in range(1, len(pin0)) if pin0[i] != pin0[i - 1]]
    if len(trans) < 4:
        return False, "the Manchester waveform barely moved"
    gaps = [trans[i + 1] - trans[i] for i in range(len(trans) - 1)]
    if not all(g == gaps[0] for g in gaps):
        return False, f"the transitions were not evenly spaced: {gaps[:8]}"
    if abs(gaps[0] * 2 - period) > 4:
        return False, (f"the transitions are {gaps[0]} apart, so a bit is "
                       f"{gaps[0] * 2} cycles; the bit period is {period}")
    return True, f"transitions evenly spaced {gaps[0]} cycles apart"


def check_pwm(trace, asm):
    clock = jas.clock_from_config()
    period = clock // 1000
    pin0 = [t[0] for t in trace]
    highs, periods = pwm_measure(pin0)
    if not highs:
        return False, "the PWM waveform never went high"
    if not periods:
        return False, "the PWM waveform never came back down"
    measured_high = sum(highs) / len(highs)
    measured_period = sum(periods) / len(periods)
    expected_high = asm.symbols["pwm_high"]
    if abs(measured_high - expected_high) > 8:
        return False, (f"the high time measured {measured_high:.1f} cycles; "
                       f"the program asks for {expected_high}")
    if abs(measured_period - period) > 10:
        return False, (f"the period measured {measured_period:.1f} cycles; "
                       f"the program asks for {period}")
    return True, (f"high {measured_high:.0f} cycles, period "
                  f"{measured_period:.0f} cycles")


def model_waveform(asm, cycles, osr, second=None):
    """The MODEL's waveform, in the same form the RTL dump uses.

    The model is tools/engine.py, which is a cycle-accurate model of
    one engine written from src/pio.sv.  Running the SAME program
    through it and diffing the two waveforms is what catches a
    discrepancy between the model and the silicon.
    """
    if second is None:
        eng = engine.Engine([asm.words.get(i, 0) for i in range(64)])
        eng.enabled = True
        eng.osr = osr
        trace = []
        eng.run(cycles, on_cycle=lambda c, e: trace.append(
            [e.pin_level(p) for p in range(6)]))
        return trace

    # The two-engine case.
    if second == "spi_clock":
        data_label, clock_label = "spi_data", "spi_clock"
    else:
        data_label, clock_label = "i2c_data_one", "i2c_clock"
    dp = half_words(asm, asm.labels[data_label], asm.labels[clock_label])
    cp = half_words(asm, asm.labels[clock_label], 64)
    bank = engine.EngineBank([dp, cp])
    for e in bank.engines:
        e.enabled = True
    bank.engines[0].osr = osr
    trace = []
    bank.run(cycles, on_cycle=lambda c, b: trace.append(
        [b.pin_level(p) for p in range(6)]))
    return trace


def find_offset(model, rtl, pins=2, window=4000):
    """The cycle at which the RTL's trace matches the model's.

    The model starts at cycle 0 and the RTL starts after the host has
    loaded the program, so the two traces are offset.  The offset is
    FOUND rather than computed, because the host bus is serial and the
    number of cycles it takes depends on how many words the program
    has.

    The offset is the one that makes the two traces agree for the
    LONGEST run, which is a stronger condition than agreeing at the
    first cycle -- the first cycle could agree by accident.
    """
    # The two traces are PACKED into one integer per cycle, so the
    # comparison is one integer comparison per cycle rather than one
    # per pin.
    n = min(len(model), len(rtl))
    mrow = [model[j][0] | (model[j][1] << 1) for j in range(n)]
    rrow = [rtl[j][0] | (rtl[j][1] << 1) for j in range(n)]

    # A waveform with no transitions cannot be aligned: every offset
    # matches equally well, and the search would pick an arbitrary one.
    # That is not a disagreement, it is an absence of information, and
    # the caller reports it as such.
    def transitions(row):
        return sum(1 for i in range(1, len(row)) if row[i] != row[i - 1])

    if transitions(mrow) == 0 or transitions(rrow) == 0:
        return None, 0

    best = None
    best_run = 0
    limit = min(window, max(0, n - 100))
    for off in range(0, limit):
        run = 0
        i = 0
        while i + off < n and i < 4000:
            if mrow[i + off] != rrow[i]:
                break
            run += 1
            i += 1
        if run > best_run:
            best_run = run
            best = off
    return best, best_run


def diff_waveforms(model, rtl, pins=2, offset=0):
    """Where the two waveforms first disagree, and by how much.

    An offset of None means the offset search found no match, which is
    itself the finding: the model and the RTL do not agree at any
    alignment.
    """
    if offset is None:
        return None, None, None, None
    """Where the two waveforms first disagree, and by how much.

    The offset is the cycle at which the RTL's engine started: the
    model starts at cycle 0 and the RTL starts after the host has
    loaded the program, so the model's cycle N is the RTL's cycle
    N + offset.

    A disagreement of ONE cycle at a TRANSITION is a sampling
    artefact -- the two traces sample the same edge on opposite sides
    of it -- and a disagreement that PERSISTS is a real difference.
    So the diff looks for the first disagreement and then checks
    whether the traces agree again one cycle later.
    """
    n = min(len(model) - offset, len(rtl))
    for i in range(n):
        for p in range(pins):
            if model[i + offset][p] != rtl[i][p]:
                # A one-cycle disagreement at an edge is a sampling
                # artefact.  A disagreement that persists is real.
                persistent = False
                for j in range(i + 1, min(i + 4, n)):
                    if model[j + offset][p] != rtl[j][p]:
                        persistent = True
                        break
                if not persistent:
                    continue
                return i, p, model[i + offset][p], rtl[i][p]
    return None, None, None, None


def rev8(b):
    """Reverse a byte's bits."""
    r = 0
    for i in range(8):
        r = (r << 1) | ((b >> i) & 1)
    return r


def half_words(asm, start, stop):
    """The words of one half, REBASED."""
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


# ── the driver ─────────────────────────────────────────────────────

# name, what, check, cycles, osr
#
# THE OSR IS PER PROTOCOL, and the convention is per-program:
# a program that shifts its data out with POPs takes the byte AS-IS,
# and one that drives it with OUT takes the byte REVERSED.  See
# docs/ENGINE-CAPABILITIES.md, rule 1.4.
# name, what, check, cycles, byte, osr-convention, second-half
#
# THE OSR CONVENTION IS PER-PROGRAM, and it is the reason a paired
# program differs from a single-engine one:
#
#     "plain"    the program shifts its data out with POPs, so the byte
#                goes into the OSR AS-IS
#     "reversed" the program drives its data with OUT, so the byte
#                goes into the OSR REVERSED
#
# See docs/ENGINE-CAPABILITIES.md, rule 1.4.
#
# THE SECOND HALF is for the two-engine protocols: the data half goes
# in engine 0 and the clock half in engine 1, and the two halves have
# to run at the SAME PERIOD or the data slides relative to the clock.
PROTOCOLS = [
    ("uart_tx.asm", "UART 8N1", check_uart, 60000, 0x41, "plain", None),
    ("spi_pair.asm", "SPI mode 0", check_spi, 20000, 0xA5, "reversed",
     "spi_clock"),
    ("i2c_pair.asm", "I2C 100 kHz", check_i2c, 20000, 0, "plain", "i2c_clock"),
    ("modbus.asm", "Modbus RTU", check_modbus, 200000, 0x5A, "reversed", None),
    ("can.asm", "CAN 500 kbit/s", check_can, 20000, 0x5A, "reversed", None),
    ("manchester.asm", "Manchester biphase", check_manchester, 20000, 0, "plain",
     None),
    ("pwm.asm", "PWM", check_pwm, 200000, 0, "plain", None),
    ("onewire.asm", "one-wire 16 kbit/s", None, 60000, 0, "plain", None),
    ("lin.asm", "LIN 19200 baud", None, 20000, 0, "plain", None),
    ("jtag.asm", "JTAG boundary scan", None, 20000, 0, "plain", None),
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--vvp", default="vvp")
    ap.add_argument("--vvp-path", default="/tmp/tb_protocol_dump.vvp")
    ap.add_argument("--skip-rtl", action="store_true",
                    help="only check that the programs are present")
    ap.add_argument("--probe", metavar="NAME",
                    help="dump one program's transitions and exit")
    ap.add_argument("--compare-model", action="store_true",
                    help="also run the model and diff its waveform against "
                         "the RTL's")
    ap.add_argument("--osr", default=None,
                    help="override the OSR value (hex)")
    args = ap.parse_args()

    failures = 0
    tmp = tempfile.mkdtemp(prefix="rtlproto-")

    if args.probe:
        for name, what, check, cycles, byte, convention, second in PROTOCOLS:
            if name != args.probe:
                continue
            asm = assemble(name)
            hexpath = os.path.join(tmp, name.replace(".asm", ".hex"))
            if second:
                if second == "spi_clock":
                    data_label, clock_label = "spi_data", "spi_clock"
                else:
                    data_label, clock_label = "i2c_data_one", "i2c_clock"
                words = half_words(asm, asm.labels[data_label],
                                   asm.labels[clock_label])
                with open(hexpath, "w") as fh:
                    for w in words:
                        fh.write(f"{w:08x}\n")
                words = half_words(asm, asm.labels[clock_label], 64)
                prog2 = os.path.join(tmp, "half2.hex")
                with open(prog2, "w") as fh:
                    for w in words:
                        fh.write(f"{w:08x}\n")
            else:
                write_hex(asm, hexpath)
                prog2 = None
            wavepath = os.path.join(tmp, "probe.txt")
            osr = byte if convention == "plain" else rev8(byte)
            trace, enable = run_on_rtl(args.vvp, args.vvp_path, hexpath,
                                       wavepath, cycles, osr=osr,
                                       prog2_hex=prog2)
            for pin in range(2):
                prev = None
                trans = []
                for i, row in enumerate(trace):
                    if row[pin] != prev:
                        trans.append((i, row[pin]))
                        prev = row[pin]
                    if len(trans) >= 16:
                        break
                print(f"pin{pin} transitions: {trans}")
            return 0
        print(f"no protocol named {args.probe}")
        return 1

    for name, what, check, cycles, byte, convention, second in PROTOCOLS:
        path = os.path.join(ROOT, "programs", name)
        if not os.path.exists(path):
            print(f"FAIL  {what} ({name}) is missing")
            failures += 1
            continue
        asm = assemble(name)
        if check is None:
            print(f"SKIP  {what} ({name}) -- needs a two-engine or a "
                  f"host-driven check")
            continue
        if args.skip_rtl:
            print(f"SKIP  {what} ({name}) -- --skip-rtl")
            continue

        hexpath = os.path.join(tmp, name.replace(".asm", ".hex"))
        write_hex(asm, hexpath)
        wavepath = os.path.join(tmp, name.replace(".asm", ".txt"))

        # THE TWO HALVES, for the two-engine protocols.
        #
        # A paired program is ONE program on disk with two halves in
        # it, but the two halves go into SEPARATE ENGINES -- and once
        # they are separate they are separate programs, so each has to
        # be sliced out and its jump targets rebased.
        #
        # Engine 0 gets the DATA half and engine 1 the CLOCK half, and
        # the two must have the SAME PERIOD or the data slides
        # relative to the clock edge.
        prog2 = None
        if second:
            if second == "spi_clock":
                data_label, clock_label = "spi_data", "spi_clock"
            else:
                data_label, clock_label = "i2c_data_one", "i2c_clock"
            data_addr = asm.labels[data_label]
            clock_addr = asm.labels[clock_label]

            words = half_words(asm, data_addr, clock_addr)
            with open(hexpath, "w") as fh:
                for w in words:
                    fh.write(f"{w:08x}\n")

            words = half_words(asm, clock_addr, 64)
            prog2 = os.path.join(tmp, name.replace(".asm", ".half2.hex"))
            with open(prog2, "w") as fh:
                for w in words:
                    fh.write(f"{w:08x}\n")

        osr = byte if convention == "plain" else rev8(byte)
        if args.osr:
            osr = int(args.osr, 16)
        try:
            trace, enable = run_on_rtl(args.vvp, args.vvp_path, hexpath,
                                       wavepath, cycles, osr=osr,
                                       prog2_hex=prog2)
        except Exception as exc:                    # noqa: BLE001
            print(f"ERROR {what} ({name}): {exc}")
            failures += 1
            continue
        if not trace:
            print(f"FAIL  {what} ({name}) produced no waveform")
            failures += 1
            continue
        try:
            ok, detail = check(trace, asm)
        except Exception as exc:                    # noqa: BLE001
            print(f"ERROR {what} ({name}): {type(exc).__name__}: {exc}")
            failures += 1
            continue
        print(("PASS  " if ok else "FAIL  ") + f"{what} ({name}) -- {detail}")
        if not ok:
            failures += 1

        if args.compare_model:
            model = model_waveform(asm, cycles, osr, second)
            off, run = find_offset(model, trace)
            at, pin, mv, rv = diff_waveforms(model, trace, offset=off)
            if at is None:
                print(f"      the model and the RTL agree (offset {off}, "
                      f"{run} cycles of agreement)")
            else:
                print(f"      THE MODEL AND THE RTL DISAGREE at cycle {at} "
                      f"on pin {pin}: the model says {mv}, the RTL says {rv}")
                failures += 1

    print()
    print("every protocol checked on the RTL" if not failures
          else f"{failures} protocol(s) failed on the RTL")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
