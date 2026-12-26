#!/usr/bin/env bash
# Does the IHP UDP flip-flop clock under Icarus?
#
# The gate-level simulation produces x on every output. The diagnostic
# shows the internal state is x too -- read_active is x after reset,
# when the RTL says 0.
#
# This compiles the UDP primitive on its own and drives it, so the
# question is answered by the primitive rather than by inference from
# the whole design.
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

    echo '=== compiling the probe ==='
    iverilog -g2012 -o /tmp/udp_probe.vvp \
        \"\$UDP\" test/tb_udp_probe.v 2>&1 | head -10

    echo
    echo '=== running it ==='
    vvp /tmp/udp_probe.vvp 2>&1 | tail -12
  "
