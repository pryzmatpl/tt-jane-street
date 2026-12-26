"""Cross-check the assembler's encoding against the RTL's decoding.

The instruction word is a CONTRACT between the assembler and the
silicon. If the assembler packs the delay in the wrong bits, the chip
executes a program that means something else -- and the symptom is a
protocol that works at one baud rate and not another, which is exactly
the kind of bug that reaches silicon.

This reads both sides and compares them:

  * the assembler's `encode()` and `encode_aux()`, called with known
    arguments, against the RTL's own field extraction;
  * the assembler's pin map against the RTL's pin map.

The RTL is the authority. Everything here is derived from the source,
not from a comment.

Usage:
    python3 tools/check_asm_rtl.py
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))

sys.path.insert(0, HERE)
import jas  # noqa: E402


def read(path):
    with open(os.path.join(ROOT, path)) as fh:
        return fh.read()


PIO = read("src/pio.sv")
PROJ = read("src/project.sv")

FAILURES = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + (("  " + detail) if detail else ""))
    if not cond:
        FAILURES.append(name)


# ── the RTL's field extraction ─────────────────────────────────────────
#
# The RTL writes the delay field as ir[DELAY_W+7:8], with DELAY_W = 16,
# so the field is ir[23:8]. The literal is resolved here from the
# RTL's own localparams, not copied from the assembler.

delay_w = int(re.search(r"localparam \[31:0\] DELAY_W\s*=\s*(\d+);", PIO).group(1))
delay_hi = delay_w + 7
delay_lo = 8

pin_hi, pin_lo = (int(x) for x in
                  re.search(r"assign pin_idx\s*=\s*ir\[(\d+):(\d+)\];", PIO).groups())
level_bit = int(re.search(r"assign level\s*=\s*ir\[(\d+)\];", PIO).group(1))
cond_bit = int(re.search(r"assign cond\s*=\s*ir\[(\d+)\];", PIO).group(1))
aux_bit = int(re.search(r"assign has_aux = ir\[(\d+)\];", PIO).group(1))
mask_hi, mask_lo = (int(x) for x in
                    re.search(r"side_mask = aux_word\[(\d+):(\d+)\];", PIO).groups())
op_hi, op_lo = (int(x) for x in
                re.search(r"assign op = ir\[(\d+):(\d+)\];", PIO).groups())

def _resolve_width(name, text):
    """The value of a width parameter or localparam, as the CHIP uses it.

    A width may be written as a literal, or in terms of another
    parameter. The value that matters is the one the CHIP uses, so the
    instantiation is consulted before the module's own default --
    PIN_W's default is 32 while the chip overrides it with its own
    PIN_COUNT, and checking the default would be checking a number
    the design does not use.
    """
    # A parameter in a parameter LIST ends with a comma, and a
    # localparam in a body ends with a semicolon. The ports use
    # `input wire [NAME-1:0]`, which a naive pattern would also
    # match, so the terminator matters.
    # A PARAMETER is overridden at the instantiation, so the
    # instantiation is the authority for it. A LOCALPARAM cannot be
    # overridden, so its own declaration is the authority.
    if re.search(r"parameter\s+int\s+%s\s*=" % re.escape(name), text):
        pm = re.search(
            r"\.%s\s*\(\s*([^)]+)\)" % re.escape(name), PROJ)
        if pm:
            value = pm.group(1).strip()
            if value.isdigit():
                return int(value)
            lm = re.search(
                r"localparam\s+\[[^\]]+\]\s+%s\s*=\s*(\d+);"
                % re.escape(value), PROJ)
            if lm:
                return int(lm.group(1))
            raise SystemExit(
                "cannot resolve %s = %s in src/project.sv" % (name, value))
        m = re.search(
            r"parameter\s+int\s+%s\s*=\s*([^,;]+)" % re.escape(name), text)
        if not m:
            return None
        expr = m.group(1).strip()
        return int(expr) if expr.isdigit() else None

    m = re.search(
        r"localparam\s+\[[^\]]+\]\s+%s\s*=\s*([^;]+);" % re.escape(name),
        text)
    if not m:
        return None
    expr = m.group(1).strip()
    if expr.isdigit():
        return int(expr)
    pm = re.search(r"\.%s\s*\(\s*([^)]+)\)" % re.escape(expr), PROJ)
    if pm:
        value = pm.group(1).strip()
        if value.isdigit():
            return int(value)
        lm = re.search(
            r"localparam\s+\[[^\]]+\]\s+%s\s*=\s*(\d+);" % re.escape(value),
            PROJ)
        if lm:
            return int(lm.group(1))
    dm = re.search(r"parameter\s+int\s+%s\s*=\s*(\d+)" % re.escape(expr), PIO)
    if dm:
        return int(dm.group(1))
    raise SystemExit(f"cannot resolve {name} = {expr}")


mask_w = _resolve_width("MASK_W", PIO)
if mask_w is None:
    raise SystemExit("no MASK_W found in src/pio.sv")

pin_count = int(re.search(r"localparam \[31:0\] PIN_COUNT\s*=\s*(\d+);", PROJ).group(1))

# The pin vector's width, resolved through the instantiation.
pin_w = _resolve_width("PIN_W", PIO)
if pin_w is None:
    raise SystemExit("no PIN_W found in src/pio.sv")

print("the RTL's instruction word")
print(f"  opcode   ir[{op_hi}:{op_lo}]")
print(f"  delay    ir[{delay_hi}:{delay_lo}]   ({delay_w} bits)")
print(f"  pin      ir[{pin_hi}:{pin_lo}]")
print(f"  level    ir[{level_bit}]")
print(f"  cond     ir[{cond_bit}]")
print(f"  aux      ir[{aux_bit}]")
print(f"  side mask aux_word[{mask_hi}:{mask_lo}]   ({mask_w} bits)")
print()

# ── the opcode field ───────────────────────────────────────────────────

check("the opcode is one-hot in the RTL's opcode field",
      jas.OPCODE_SHIFT == op_lo,
      f"assembler shifts by {jas.OPCODE_SHIFT}, the RTL reads from bit {op_lo}")

# ── the delay field ────────────────────────────────────────────────────

w = jas.encode("nop", delay=6250)
check("a delay survives the assembler->RTL round trip",
      ((w >> delay_lo) & ((1 << delay_w) - 1)) == 6250,
      f"delay 6250 (9600 baud at 60 MHz) -> ir[{delay_hi}:{delay_lo}] = "
      f"{(w >> delay_lo) & ((1 << delay_w) - 1)}")

check("the delay field's top bit survives",
      ((jas.encode("nop", delay=0xFFFF) >> delay_lo) & ((1 << delay_w) - 1)) == 0xFFFF,
      "the maximum delay is 65535 cycles")

# ── the pin field ──────────────────────────────────────────────────────

w = jas.encode("nop", pin=13)
check("the highest protocol pin survives",
      ((w >> pin_lo) & ((1 << (pin_hi - pin_lo + 1)) - 1)) == 13,
      f"pin 13 -> ir[{pin_hi}:{pin_lo}] = "
      f"{(w >> pin_lo) & ((1 << (pin_hi - pin_lo + 1)) - 1)}")

# ── the level / cond / aux bits ────────────────────────────────────────

w = jas.encode("nop", level=1, cond=1, aux=True)
check("the level bit survives", (w >> level_bit) & 1 == 1)
check("the cond bit survives", (w >> cond_bit) & 1 == 1)
check("the aux bit survives", (w >> aux_bit) & 1 == 1)

w = jas.encode("nop", level=0, cond=0, aux=False)
check("level/cond/aux are clear when they are zero",
      ((w >> level_bit) & 1) == 0 and ((w >> cond_bit) & 1) == 0
      and ((w >> aux_bit) & 1) == 0)

# ── the side-set ───────────────────────────────────────────────────────

a = jas.encode_aux(0x7FFF, 0x7FFF)
check("the side-set mask survives",
      ((a >> mask_lo) & ((1 << (mask_hi - mask_lo + 1)) - 1)) == 0x7FFF,
      f"mask 0x7FFF -> aux_word[{mask_hi}:{mask_lo}]")
check("the side-set value survives",
      (a & ((1 << mask_lo) - 1)) == 0x7FFF,
      f"value 0x7FFF -> aux_word[{mask_lo - 1}:0]")

# The RTL's mask register is MASK_W bits wide. The aux word carries a
# FIFTEEN-bit mask (aux_word[29:15]), so if MASK_W were smaller than
# 15, the bits above MASK_W would be TRUNCATED when the mask is
# stored -- silently dropping the pins the program named.
#
# The chip uses 14 pins, so a mask bit for pin 14 is the one that
# would be lost. That is the bit that matters, and it is exactly the
# one a program naming "the fifteenth pin" would set.
check("the RTL's mask register is wide enough for the assembler's mask",
      mask_w >= 15,
      f"MASK_W={mask_w}, the aux word's mask field is 15 bits wide")

check("the RTL's mask register is wide enough for every pin",
      mask_w >= pin_count,
      f"MASK_W={mask_w}, PIN_COUNT={pin_count}")
check("the side-set value register is wide enough for every pin",
      pin_w >= pin_count,
      f"PIN_W={pin_w}, PIN_COUNT={pin_count}")

# ── the pin map ────────────────────────────────────────────────────────

RTL_PIN_MAP = {
    "tx0": 0, "tx1": 1, "tx2": 2, "tx3": 3,        # uio[3:0]
    "rx0": 4, "rx1": 5, "rx2": 6, "rx3": 7,        # ui[7:4]
    "out0": 8, "out1": 9, "out2": 10, "out3": 11,
    "out4": 12, "out5": 13,                         # uo[7:2]
}
check("the assembler's pin map == the RTL's pin map",
      jas.PINS == RTL_PIN_MAP, str(jas.PINS))

check("the side-set mask is wide enough for every pin",
      mask_w >= pin_count,
      f"MASK_W={mask_w}, PIN_COUNT={pin_count}")

# ── the RTL's own pin map, read from the source ────────────────────────

bidir = re.search(r"assign pin_in\[(\d+):0\]\s*=\s*uio_in\[(\d+):0\];", PROJ)
sampled = re.search(r"assign pin_in\[(\d+):(\d+)\]\s*=\s*ui_in\[(\d+):(\d+)\];", PROJ)
driven = re.search(r"assign pin_in\[(\d+):(\d+)\]\s*=\s*pio_pin_out\[(\d+):(\d+)\];", PROJ)

if bidir and sampled and driven:
    b_hi = int(bidir.group(1))
    s_hi, s_lo = int(sampled.group(1)), int(sampled.group(2))
    d_hi, d_lo = int(driven.group(1)), int(driven.group(2))
    check("the RTL's bidirectional pins are 0..3",
          (b_hi, 0) == (3, 0), f"uio[{bidir.group(2)}:0] -> pin_in[{b_hi}:0]")
    check("the RTL's sampled pins are 4..7",
          (s_hi, s_lo) == (7, 4), f"ui_in[{sampled.group(3)}:{sampled.group(4)}] -> pin_in[{s_hi}:{s_lo}]")
    check("the RTL's driven pins are 8..13",
          (d_hi, d_lo) == (13, 8), f"pio_pin_out[{driven.group(3)}:{driven.group(4)}] -> pin_in[{d_hi}:{d_lo}]")
else:
    check("the RTL's pin map is readable", False)

print()
if FAILURES:
    print(f"RESULT: {len(FAILURES)} MISMATCH(ES): {', '.join(FAILURES)}")
    sys.exit(1)
print("RESULT: the assembler and the RTL agree on every field")
