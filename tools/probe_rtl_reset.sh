#!/usr/bin/env bash
# Run the RTL probe: the RTL, with the SAME stimulus the gate-level probe
# used, reading the SAME signals.
#
# The gate-level run leaves `read_active` at 1 after reset, which drives
# HOST_RVALID high and fails the reset check. This probe runs the RTL
# with the same stimulus and reads the same signals, so the comparison
# tells us whether the difference is in the netlist or in the testbench.
set -uo pipefail

REPO=/home/piotro/.jaisiu/workspace/tt-jane-street

docker run --rm \
  -v "$REPO:$REPO" \
  -w "$REPO" \
  --entrypoint bash tt-ci-repro:gatesim \
  -lc '
    iverilog -g2012 -o /tmp/rtl_probe.vvp \
      src/project.sv src/pio.sv test/rtl_probe.v 2>&1 \
      | grep -v "sorry: constant selects" | head -10
    echo "=== running ==="
    vvp /tmp/rtl_probe.vvp
  '
