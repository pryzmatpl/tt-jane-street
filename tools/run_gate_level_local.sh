#!/usr/bin/env bash
# Run the gate-level simulation, in the flow image.
#
# The gate-level sim links the POST-SYNTHESIS NETLIST against the
# PDK's standard-cell models and runs the SAME testbench the RTL test
# uses. It needs iverilog, which the flow image has and the host does
# not.
#
# The competition says gate-level simulation is "strongly recommended",
# so it is worth running before the submission rather than after.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
PDK_ROOT="${PDK_ROOT:-/home/piotro/.jaisiu/workspace/tt-pdk-ci}"

# The script looks for $PDK_ROOT/ihp-sg13cmos5l/libs.ref/..., so the
# PDK ROOT is mounted, not the PDK itself.
docker run --rm \
  -v "$REPO:/work" -w /work \
  -v "$PDK_ROOT:/pdk" \
  -e "PDK_ROOT=/pdk" \
  --entrypoint bash \
  ghcr.io/librelane/librelane:3.1.0rc1 -lc "
    bash /work/test/run_gate_level_sim.sh
  "
