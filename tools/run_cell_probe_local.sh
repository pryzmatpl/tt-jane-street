#!/usr/bin/env bash
# Does the patched IHP CELL MODEL clock, and does the netlist's own
# clock reach the flip-flops?
#
# The UDP primitive clocks fine on its own, and the gate-level
# simulation still produces x on every output. This instantiates one
# cell from the patched model and drives it exactly as the netlist
# does.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
PDK_ROOT="${PDK_ROOT:-/home/piotro/.jaisiu/workspace/tt-pdk-ci}"

docker run --rm \
  -v "$REPO:/work" -w /work \
  -v "$PDK_ROOT:/pdk" \
  --entrypoint bash \
  ghcr.io/librelane/librelane:3.1.0rc1 -lc "
    set -uo pipefail
    cd /work
    CELLMODELS=/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_stdcell.v
    UDP=/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_udp.v

    echo '=== patching ==='
    rm -rf /tmp/patched; mkdir -p /tmp/patched
    python3 test/patch_cell_models_for_sim.py --in \"\$CELLMODELS\" --out /tmp/patched/cells.v 2>&1 | tail -4

    echo
    echo '=== the patched flip-flop ==='
    grep -n -A6 'module sg13cmos5l_dfrbpq_1' /tmp/patched/cells.v | head -14

    echo
    echo '=== compiling the cell probe ==='
    iverilog -g2012 -o /tmp/cell_probe.vvp \
        \"\$UDP\" /tmp/patched/cells.v test/tb_cell_probe.v 2>&1 | head -10

    echo
    echo '=== running it ==='
    vvp /tmp/cell_probe.vvp 2>&1 | tail -12
  "
