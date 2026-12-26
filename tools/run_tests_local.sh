#!/usr/bin/env bash
# Run the chip's own test suite, the way the CI's test job does.
#
# The CI runs:
#
#   cd test
#   make clean
#   make TOOLS_REF=../tt-support-tools PDK_ROOT=/home/runner/pdk
#   python -m cocotb_tools.check_results results.xml
#
# It needs iverilog, cocotb and the IHP PDK. The flow image has
# iverilog, so the image is the flow image plus cocotb from
# test/requirements.txt, and the PDK is mounted rather than baked in.
#
# WHY IT MATTERS
#
# The cocotb test is the strongest verification this repository has. It
# drives the RTL through the host bus exactly as a program loader would,
# and it checks that a DIFFERENT program produces a DIFFERENT waveform.
# That is the competition's own definition of a protocol emulator:
# "someone can write a brand new program for your chip after it's been
# made and have it speak a protocol you never planned for".
#
# WHY NOT `make`
#
# The nix-based flow image has no make, and the test Makefile needs it.
# The steps below are the Makefile's steps, run directly -- so this
# script and the Makefile are two ways of doing the same thing, and the
# CI still uses the Makefile.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${IMAGE:-tt-test:local}"
PDK_ROOT="${PDK_ROOT:-/home/node/.jaisiu/workspace/tt-pdk-ci}"

echo "=== building the test image ==="
docker build -f tools/Dockerfile.test -t "$IMAGE" . 2>&1 | tail -4

echo
echo "=== running the tests ==="
docker run --rm \
  -v "$REPO:/work" -w /work \
  -v "$PDK_ROOT:/pdk" \
  -e "PDK_ROOT=/pdk" \
  --entrypoint bash \
  "$IMAGE" -lc '
    set -uo pipefail
    cd /work/test
    rm -rf sim_build results.xml

    echo "--- the assembler tests (pytest) ---"
    python3 -m pytest test_jas.py -q 2>&1 | tail -8

    echo
    echo "--- the flow-configuration guards ---"
    python3 /work/tools/check_tools_ref.py 2>&1 | tail -4
    python3 /work/tools/check_pinned_actions.py 2>&1 | tail -3
    python3 /work/tools/check_config_merge.py --tools /work/tt-support-tools 2>&1 | tail -4
    python3 /work/tools/check_power_pins.py --pdk-root /pdk 2>&1 | tail -6

    echo
    echo "--- the assembler against the RTL ---"
    python3 /work/tools/check_asm_rtl.py 2>&1 | tail -6

    echo
    echo "--- the cocotb gate-level test ---"
    CM=$(python3 /work/test/cocotb_makefiles.py) || exit 1
    export PYTHONPATH=/work/test:$PYTHONPATH
    make -f "$CM/Makefile.sim" \
        SIM=icarus TOPLEVEL_LANG=verilog \
        VERILOG_SOURCES="/work/src/project.sv /work/src/pio.sv /work/test/tb_cocotb.v" \
        TOPLEVEL=tt_um_jane_street_cocotb MODULE=test \
        COMPILE_ARGS="-g2012" 2>&1 | tail -25
    echo
    echo "--- the cocotb results ---"
    python3 /work/test/check_results.py results.xml
  '
