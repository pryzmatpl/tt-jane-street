#!/usr/bin/env bash
# ===========================================================================
# build.sh -- build the Jane Street protocol emulator bitstream for the
# ALINX AX7010 (Zynq-7000 xc7z010-clg400).
#
#   ./build.sh [DEVICE] [FREQ_MHZ]
#
#   DEVICE   the full part name, default xc7z010clg400-1
#   FREQ_MHZ the target clock, default 50 (the board's native oscillator)
#
# The flow is the open one (no Vivado -- Vivado is not installed on the
# host and the BASIC tier is a large download):
#
#   yosys          -> build/jane.json      (the netlist)
#   nextpnr-xilinx -> build/jane.fasm     (place & route) + build/report.json
#   fasm2frames    -> build/jane.frames   (the configuration frames)
#   xc7frames2bit  -> build/jane.bit      (the bitstream to load over JTAG)
#
# nextpnr-xilinx finds the chipdb through a path relative to the
# executable, so it must be run from the toolchain's own prefix.
#
# THE DESIGN IS THE TINY TAPEOUT RTL, UNCHANGED.
#
# synth/synth.ys reads ../src/pio.sv and ../src/project.sv -- this
# repository's own sources, the same ones the tape-out flow reads.  There
# is no second copy of the RTL in the FPGA flow, so the bitstream cannot
# drift away from the chip that is being submitted.
#
# ROUTER: router2, NOT router1.  MEASURED.
#
# router1 was run on this design for 19 hours 9 minutes and never
# converged: it reached router iteration 99,000 with the overused-net
# count oscillating between 280 and 500 instead of falling toward zero.
# router2 reaches a routed design in a small fraction of that.  The
# router is overridable so the choice can be re-measured:
#
#   NPNR_ROUTER=router1 ./build.sh
#
# PLACER: the simulated-annealing placer, NOT the heap placer.  MEASURED.
#
# The heap placer stalled on this design: it ran four analytical
# iterations and then stopped making progress for over thirteen minutes
# on a 16085-cell design.  The CORDIC's build on the same board used the
# heap placer and converged, but that design is an order of magnitude
# smaller -- roughly 1500 cells against this one's 16085, most of the
# difference being the 8192 flip-flops of the engine bank's instruction
# memory.
#
#   NPNR_PLACER=heap ./build.sh
#
# THREADS: 16 by default.  MEASURED.
#
# With all 24 of the host's cores, nextpnr dies part way through the
# routing with no error message -- the process just goes away.  Four
# threads routes the same design without trouble; 16 is the middle
# ground, and it is what the passing build used.
#
#   NPNR_THREADS=4 ./build.sh
#
# ROUTER2 CONGESTION MULTIPLIER AND BLACK-BOX BUDGET.  MEASURED.
#
# These are the settings that finally produced a converging route, and
# they were MEASURED, not guessed.  The history, because the failures
# are the point:
#
#   route5   froze at router iteration 99 with overused = 12930 -- the
#            default congestion multiplier of 2.0 is what diverges.
#   route9   diverged the same way: 30476 -> a minimum of 1498 at
#            iteration 28 -> back up to 3252 at iteration 47, i.e. 217 %
#            of its own best value.
#   route10  ran with the default multiplier and was still sitting in
#            the placer.
#   route11  CONVERGED, with the settings below: a small congestion
#            multiplier, the router2 black-box budget enabled, and a
#            bounded black-box expansion.  The overused-net count fell
#            2 2 2 2 1 1 1 0 to zero and the router reported
#            "Program finished normally", at 51.35 MHz against a 50 MHz
#            constraint.
#
# Without these the build does not reliably converge, so they are the
# DEFAULT here, not an override.  They are still overridable, because
# the point of a measured setting is that it can be re-measured:
#
#   NPNR_CONG_MULT=2.0 ./build.sh          # the diverging default
#   NPNR_NO_BB_BUDGET=1 ./build.sh          # without the budget
#
# Run it on the host:
#   ./build.sh
# ===========================================================================
set -euo pipefail

DEVICE="${1:-xc7z010clg400-1}"
FREQ="${2:-50}"
TOP="jane_top_x"

HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

TOOLCHAIN="${OPENXC7_HOME:-$HOME/jtag-work/oxc7}"
DB_ROOT="$TOOLCHAIN/share/nextpnr/external/prjxray-db/zynq7"
PART_DIR="$DB_ROOT/$DEVICE"
OSS="${OSS_HOME:-$HOME/jtag-work/oss/oss-cad-suite}"

mkdir -p build

# Some of the files in build/ were written by a container run and are
# owned by root, which the host-side tool cannot overwrite.  They are
# removed here so the build starts from a clean directory.
rm -f build/jane.json build/jane_synth.v build/jane.fasm \
      build/jane.frames build/jane.bit build/nextpnr.log \
      build/report.json

echo "=== 1/4 synthesis ==="
# The tool comes from the OSS CAD Suite, unpacked at $OSS_HOME.  It is
# used straight from that tree rather than from a container image: the
# host is shared and starting a container on it is often slow.
export PATH="$OSS/bin:$PATH"
CELLS_LIB="${CELLS_LIB:-$OSS/share/yosys/xilinx/cells_xtra.v}"
if [ ! -r "$CELLS_LIB" ]; then
    echo "the Xilinx cell library is not readable at $CELLS_LIB" >&2
    echo "set OSS_HOME to the OSS CAD Suite root" >&2
    exit 1
fi
# The library is read FIRST, as its own -p, because yosys does NOT
# expand shell environment variables inside a script file.  A script
# that names $CELLS_LIB fails with "File `$CELLS_LIB' not found" --
# measured, both the bare and the braced form.  The shell expands it
# here, before yosys sees it, and yosys runs the -p arguments in
# order, so the library is in the design when synth.ys runs.
#
# See synth/synth.ys, which explains this at the point it matters.
yosys -q \
    -p "read_verilog -sv -lib $CELLS_LIB" \
    -p "script synth/synth.ys"

echo "=== 2/4 place and route (nextpnr-xilinx) ==="
# The log goes to a file in the build directory; the directory is owned
# by the user, but the synthesis step above can run as root and leave
# root-owned files behind, so the log is removed first.
rm -f "$HERE/build/nextpnr.log"
# The router2 congestion settings.  See the ROUTER2 CONGESTION MULTIPLIER
# block in the header for the measurement behind each default.
NPNR_EXTRA=()
if [ -n "${NPNR_CONG_MULT:-}" ]; then
    NPNR_EXTRA+=(--router2-cong-mult "$NPNR_CONG_MULT")
else
    NPNR_EXTRA+=(--router2-cong-mult 0.1)
fi
if [ "${NPNR_NO_BB_BUDGET:-0}" != "1" ]; then
    NPNR_EXTRA+=(--router2-bb-budget)
    NPNR_EXTRA+=(--router2-bb-expand-max "${NPNR_BB_EXPAND_MAX:-3}")
fi
( cd "$TOOLCHAIN" && ./bin/nextpnr-xilinx \
    --json "$HERE/build/jane.json" \
    --top "$TOP" \
    --device "$DEVICE" \
    -o "xdc=$HERE/synth/jane.xdc" \
    -o "fasm=$HERE/build/jane.fasm" \
    --report "$HERE/build/report.json" \
    --freq "$FREQ" \
    --threads "${NPNR_THREADS:-16}" \
    --placer "${NPNR_PLACER:-sa}" \
    --router "${NPNR_ROUTER:-router2}" \
    "${NPNR_EXTRA[@]}" \
    > "$HERE/build/nextpnr.log" 2>&1 )
tail -40 "$HERE/build/nextpnr.log"

if [ ! -f "$HERE/build/jane.fasm" ]; then
    echo "nextpnr produced no .fasm -- the routing did not complete" >&2
    echo "the full log is at build/nextpnr.log" >&2
    exit 1
fi

echo "=== 3/4 frames (fasm2frames) ==="
# fasm2frames writes the frames to stdout.
( cd "$TOOLCHAIN" && ./bin/fasm2frames \
    --part "$DEVICE" \
    --db-root "$DB_ROOT" \
    "$HERE/build/jane.fasm" > "$HERE/build/jane.frames" )

echo "=== 4/4 bitstream (xc7frames2bit) ==="
( cd "$TOOLCHAIN" && ./bin/xc7frames2bit \
    --part_name "$DEVICE" \
    --part_file "$PART_DIR/part.yaml" \
    --frm_file "$HERE/build/jane.frames" \
    --output_file "$HERE/build/jane.bit" )

echo "=== report ==="
ls -la "$HERE/build/"
echo
echo "bitstream: $HERE/build/jane.bit"
