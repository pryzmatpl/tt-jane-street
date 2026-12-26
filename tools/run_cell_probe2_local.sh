#!/usr/bin/env bash
# Why does the patched cell model output x?
#
# The UDP primitive clocks correctly on its own, and the patched cell
# model around it outputs x. This rebuilds the model's structure with
# the specify block removed, which isolates the specify block as the
# cause or clears it.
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
    UDP=/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_udp.v

    echo '=== compiling the no-specify probe ==='
    iverilog -g2012 -o /tmp/cell_probe2.vvp \
        \"\$UDP\" test/tb_cell_probe2.v 2>&1 | head -10

    echo
    echo '=== running it ==='
    vvp /tmp/cell_probe2.vvp 2>&1 | tail -10
  "
