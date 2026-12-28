#!/usr/bin/env bash
# ===========================================================================
# validate.sh -- validate the Jane Street protocol emulator on the ALINX
# AX7010, on real silicon, over JTAG.
#
# WHAT THIS DOES
#
#   1. Loads the bitstream into the board's PL over JTAG.
#   2. Reads back the JTAG chain, to prove the board is there and the
#      bitstream is loaded.
#   3. Loads PROGRAM A into engine 0, enables it, and samples the
#      protocol pin over JTAG.
#   4. Loads PROGRAM B into engine 0, enables it, and samples the same
#      pin.
#   5. COMPARES the two waveforms.
#
# WHY STEP 5 IS THE TEST
#
#   The Jane Street design's central claim is that the protocol lives in
#   the PROGRAM, not in the silicon.  If the chip produced the same
#   waveform for two different programs, it would be running a hardwired
#   protocol and the design would be pointless.
#
#   So the two programs differ ONLY in their delay fields -- the same
#   side-set, the same loop, the same pin -- and the two waveforms have
#   to differ.  That is the property the design is for.
#
#   The comparison is on the DUTY CYCLE: the fraction of samples in
#   which the pin reads high.  Program A holds the pin low for 3 cycles
#   and high for 7, so it reads high about 7/10 of the time.  Program B
#   swaps them, so it reads high about 3/10 of the time.
#
#   The two duty cycles have to be far apart.  How far is a judgement
#   call, so the threshold is stated in the script and printed with the
#   result: the two duty cycles must differ by at least 0.20.
#
# WHAT IT DOES NOT PROVE
#
#   A Zynq-7000 is 28 nm Xilinx FPGA fabric.  The Jane Street die is
#   130 nm IHP standard cells.  Running the RTL on the board proves the
#   LOGIC is right on real silicon; it proves nothing about the
#   taped-out die's timing, power, area or foundry DRC.  Those are in
#   this repository's own docs, measured on the real flow.
#
#   The JTAG sampling rate is also much slower than the chip's 50 MHz
#   clock, so the samples are a SPARSE view of the waveform, not a
#   scope capture.  That is why the property tested is the duty cycle
#   over many samples rather than an exact edge count.
#
# THE PROGRAMS ARE ASSEMBLED BY THE TAPE-OUT'S OWN ASSEMBLER
#
#   jas.py is this repository's assembler -- the same one the CI's
#   assembler tests exercise and the same one a competitor would use to
#   write a protocol.  The words loaded into the chip are the words the
#   tape-out would load, not a transcription of them.
# ===========================================================================
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
cd "$HERE"

BIT="${JANE_BIT:-$HERE/build/jane.bit}"
TOOL="${JANE_TOOL:-$HERE/build/jane_jtag}"
CABLE="digilent_hs2"
BOARD="zybo_z7_10"
OFL="/opt/ofl/build/openFPGALoader"

# The workspace is mounted into the container as /work.  The FPGA
# directory is the REPOSITORY's own fpga/ directory, so the tool is
# built and run from the same tree the bitstream came from.
WS="${JANE_WS:-$REPO}"
FPGA_REL="${JANE_FPGA_REL:-fpga}"

# The duty cycles must differ by at least this much.
THRESHOLD="${JANE_THRESHOLD:-0.20}"

if [ ! -f "$BIT" ]; then
    echo "no bitstream at $BIT -- run ./build.sh first" >&2
    exit 1
fi

# ── the JTAG host tool ──────────────────────────────────────────────
#
# The tool is linked against openFPGALoader's own object files, NOT
# against a shared library: the ofl:local image builds openFPGALoader
# as a program, and there is no libopenFPGALoader.so to link against.
# The CORDIC's own build script (fpga-jtag/server/build_cordic_jtag.sh)
# works the same way, and that is the pattern followed here.
if [ ! -x "$TOOL" ]; then
    echo "=== building the JTAG host tool ==="
    docker run --rm \
        -v "$WS":/work \
        -w "/work/$FPGA_REL" \
        ofl:local sh -c "
            set -e
            OFL=/opt/ofl
            LOG=/work/$FPGA_REL/build/oflobj
            mkdir -p \"\$LOG\"
            cd \"\$OFL\"
            mkdir -p build && cd build
            cmake .. -DCMAKE_BUILD_TYPE=Release -DENABLE_CABLE_LIBFTDI=ON \
                > \"\$LOG/cmake.log\" 2>&1 || { tail -20 \"\$LOG/cmake.log\"; exit 1; }
            make -j4 openFPGALoader > \"\$LOG/make.log\" 2>&1 \
                || { tail -20 \"\$LOG/make.log\"; exit 1; }
            OBJS=\$(find . -name '*.o' ! -name 'main.cpp.o' | tr '\n' ' ')
            g++ -O2 -std=c++17 -o /work/$FPGA_REL/build/jane_jtag \
                /work/$FPGA_REL/rtl/jane_jtag.cpp \$OBJS \
                -I\"\$OFL/src\" \
                \$(pkg-config --cflags --libs libftdi1) -ludev -lhidapi-hidraw -lz \
                2>&1 | tail -30
            ls -la /work/$FPGA_REL/build/jane_jtag
        "
fi

echo
echo "=== 1/5 load the bitstream into the PL over JTAG ==="
# The bitstream goes into the PL's volatile configuration (SRAM).
#
# The board's QSPI flash cannot be written from the JTAG side on a
# Zynq-7000 -- openFPGALoader says so outright ("can't flash
# non-volatile memory for Zynq7000 devices, SPI Flash access is only
# available from PS side") -- so the design has to be reloaded after
# every power cycle until a PS boot image takes over.
docker run --rm --privileged \
    -v /dev/bus/usb:/dev/bus/usb \
    -v "$WS":/work \
    ofl:local sh -c "$OFL -c $CABLE -b $BOARD /work/$FPGA_REL/build/jane.bit"

echo
echo "=== 2/5 the chain after loading ==="
docker run --rm --privileged \
    -v /dev/bus/usb:/dev/bus/usb \
    ofl:local sh -c "$OFL -c $CABLE --detect"

echo
echo "=== 3/5 assemble the two programs ==="
# The programs are assembled with the tape-out's OWN assembler, so the
# words loaded into the chip are the words the tape-out would load.
JAS="/work/$FPGA_REL/../tools/jas.py"
mkdir -p build
python3 "$JAS" -o build/progA.hex --listing build/progA.lst \
        "$HERE/tb/progA.asm"
python3 "$JAS" -o build/progB.hex --listing build/progB.lst \
        "$HERE/tb/progB.asm"
echo "--- progA ---"; cat build/progA.hex
echo "--- progB ---"; cat build/progB.hex

run_jtag () {
    # The tool needs the USB bus and the board's rules.
    docker run --rm --privileged \
        -v /dev/bus/usb:/dev/bus/usb \
        -v "$WS":/work \
        -w "/work/$FPGA_REL" \
        ofl:local "/work/$FPGA_REL/build/jane_jtag" "$@"
}

echo
echo "=== 4/5 load and sample each program ==="
#
# The engine is disabled first, then the program is loaded, then the
# engine is enabled.  That order is not cosmetic: the tape-out's own
# cocotb test checks that the engine does NOT run before it is enabled,
# and that is a property worth keeping on real silicon too.
#
# The host bus is nibble-wide, so loading a 6-word program is 6 * 2
# host writes (index + data) plus the enable write.  Each host write is
# a JTAG frame pair.

echo "--- program A ---"
run_jtag write 0x5 0x0            # disable the engine
run_jtag write 0x8 0x0            # window -> engine 0
run_jtag load 0 build/progA.hex
run_jtag write 0x5 0x1            # enable the engine
run_jtag waveform 0 0 64 > build/waveA.csv
echo "--- program B ---"
run_jtag write 0x5 0x0            # disable the engine
run_jtag write 0x8 0x0            # window -> engine 0
run_jtag load 0 build/progB.hex
run_jtag write 0x5 0x1            # enable the engine
run_jtag waveform 0 0 64 > build/waveB.csv

echo
echo "--- the samples ---"
echo "A:"; head -8 build/waveA.csv; echo "..."; tail -3 build/waveA.csv
echo "B:"; head -8 build/waveB.csv; echo "..."; tail -3 build/waveB.csv

echo
echo "=== 5/5 compare the two waveforms ==="
python3 - "$THRESHOLD" <<'PY'
import sys, csv

threshold = float(sys.argv[1])

def duty(path):
    with open(path) as f:
        rows = list(csv.DictReader(f))
    levels = [int(r['pin_level']) for r in rows]
    if not levels:
        raise SystemExit(f"{path}: no samples")
    high = sum(levels)
    return high / len(levels), len(levels), high

da, na, ha = duty('build/waveA.csv')
db, nb, hb = duty('build/waveB.csv')

print(f"program A: {ha}/{na} samples high, duty cycle {da:.3f}")
print(f"program B: {hb}/{nb} samples high, duty cycle {db:.3f}")
print(f"threshold: the two duty cycles must differ by at least {threshold:.3f}")

diff = abs(da - db)
if diff < threshold:
    print(f"FAIL: the duty cycles differ by only {diff:.3f}")
    print("The chip produced the SAME waveform for two different programs.")
    print("That is the failure the design's own property test exists to catch.")
    sys.exit(1)

print(f"PASS: the duty cycles differ by {diff:.3f} (>= {threshold:.3f})")
print("Two different programs produced two different waveforms on real silicon.")
PY

echo
echo "=== done ==="
