#!/usr/bin/env bash
# Run the gate-level DIAGNOSTIC testbench, in the flow image.
#
# The gate-level simulation fails: the post-synthesis netlist and the
# RTL disagree. docs/VERIFICATION.md records the finding -- read_active
# is 1 in the netlist after reset, which drives HOST_RVALID high -- and
# this runs the instrument that narrows it down.
#
# It prints the chip's state after every step, so the two levels can
# be compared line by line.
#
# It reuses the gate-level script's own cell-model patching, because
# the patching is not a detail: without it every delayed_ signal is an
# undriven wire, every one of them is x, and a single x on the clock
# makes the whole simulation meaningless.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
PDK_ROOT="${PDK_ROOT:-/home/piotro/.jaisiu/workspace/tt-pdk-ci}"

docker run --rm \
  -v "$REPO:/work" -w /work \
  -v "$PDK_ROOT:/pdk" \
  -e "PDK_ROOT=/pdk" \
  --entrypoint bash \
  ghcr.io/librelane/librelane:3.1.0rc1 -lc "
    set -uo pipefail
    cd /work

    NETLIST=\${GL_NETLIST:-runs/wokwi/13-openroad-floorplan/tt_um_jane_street.nl.v}
    CELLMODELS=/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_stdcell.v
    UDP=/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_udp.v

    echo '=== the netlist ==='
    ls -la \"\$NETLIST\" || exit 1

    echo
    echo '=== patching the cell models ==='
    PATCHED=/tmp/gl-cellmodels
    rm -rf \"\$PATCHED\"; mkdir -p \"\$PATCHED\"
    python3 test/patch_cell_models_for_sim.py --in \"\$CELLMODELS\" --out \"\$PATCHED/cells.v\" 2>&1 | tail -5 || exit 1

    echo
    echo '=== compiling the diagnostic testbench ==='
    iverilog -g2012 -o /tmp/gl_diag.vvp \
        \"\$UDP\" \
        \"\$PATCHED/cells.v\" \
        \"\$NETLIST\" \
        test/tb_gl_diag.v 2>&1 | grep -v 'coerced to inout' | head -10

    echo
    echo '=== running it ==='
    vvp /tmp/gl_diag.vvp 2>&1 | tail -20
  "
