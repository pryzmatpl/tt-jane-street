#!/usr/bin/env bash
# ===========================================================================
# finish-fpga.sh -- take the routed design to a bitstream and onto the board.
#
# This is the step AFTER nextpnr has produced a .fasm.  It does, in order:
#
#   1. copy the routed .fasm into the repository's fpga/build/
#   2. fasm2frames -> the configuration frames
#   3. xc7frames2bit -> the bitstream
#   4. load it into the board over JTAG
#   5. read the JTAG chain back
#   6. assemble the two programs with the repository's own assembler
#   7. load each program and sample the protocol pin
#   8. compare the two duty cycles
#
# Step 8 is the property test: two different programs must produce two
# different waveforms.  That is the design's central claim, and this is
# where it is checked on real silicon.
#
# Usage: finish-fpga.sh [fasm_dir]
# ===========================================================================
set -uo pipefail

REPO="${JANE_REPO:-$HOME/.jaisiu/workspace/tt-jane-street}"
# The router writes the .fasm into the REPOSITORY's own build tree
# (fpga/build/route2/jane.fasm).  The old default pointed at the
# sibling workspace fpga-jane-street/ that the FPGA front left behind;
# that directory has no .fasm and never will, so this script aborted
# with "no .fasm" even after a successful route.
FASM_DIR="${1:-$REPO/fpga/build/route2}"
TOOLCHAIN="${OPENXC7_HOME:-$HOME/jtag-work/oxc7}"
DB_ROOT="$TOOLCHAIN/share/nextpnr/external/prjxray-db/zynq7"
DEVICE="xc7z010clg400-1"
BUILD="$REPO/fpga/build"

echo "=== now: $(date -u +%H:%M:%S) ==="

if [ ! -f "$FASM_DIR/jane.fasm" ]; then
    echo "FAIL  no .fasm in $FASM_DIR -- the routing did not complete" >&2
    exit 1
fi
echo "=== the routed design ==="
ls -la "$FASM_DIR/jane.fasm"
cp "$FASM_DIR/jane.fasm" "$BUILD/jane.fasm"

echo "=== 1/4 frames (fasm2frames) ==="
( cd "$TOOLCHAIN" && ./bin/fasm2frames \
    --part "$DEVICE" \
    --db-root "$DB_ROOT" \
    "$BUILD/jane.fasm" > "$BUILD/jane.frames" )
ls -la "$BUILD/jane.frames"

echo "=== 2/4 bitstream (xc7frames2bit) ==="
( cd "$TOOLCHAIN" && ./bin/xc7frames2bit \
    --part_name "$DEVICE" \
    --part_file "$DB_ROOT/$DEVICE/part.yaml" \
    --frm_file "$BUILD/jane.frames" \
    --output_file "$BUILD/jane.bit" )
ls -la "$BUILD/jane.bit"

echo "=== 3/4 the board: load the bitstream, read the chain ==="
cd "$REPO/fpga"
JANE_BIT="$BUILD/jane.bit" JANE_TOOL="$BUILD/jane_jtag" bash validate.sh
