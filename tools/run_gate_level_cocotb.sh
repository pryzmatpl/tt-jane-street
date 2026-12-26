#!/usr/bin/env bash
# Run the gate-level cocotb test, the way the CI's gl_test job does.
#
# The CI does:
#
#   cp tt_submission/*.v test/gate_level_netlist.v
#   cd test
#   make clean
#   GATES=yes make
#
# So this does the same, with the netlist from the local flow run.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
PDK_ROOT="${PDK_ROOT:-/home/piotro/.jaisiu/workspace/tt-pdk-ci}"

# The netlist: the current flow run's, or whatever GL_NETLIST names.
NETLIST="${GL_NETLIST:-}"
if [ -z "$NETLIST" ]; then
  for c in "$REPO"/runs/*/13-openroad-floorplan/*.nl.v \
           "$REPO"/runs/*/44-openroad-resizertimingpostgrt/*.nl.v; do
    if [ -f "$c" ]; then NETLIST="$c"; break; fi
  done
fi
if [ -z "$NETLIST" ] || [ ! -f "$NETLIST" ]; then
  echo "no gate-level netlist found; run the flow first"
  exit 1
fi

echo "=== the netlist ==="
ls -la "$NETLIST"

echo
echo "=== running the gate-level cocotb test ==="
docker run --rm \
  -v "$REPO:/work" -w /work \
  -v "$PDK_ROOT:/pdk" \
  -e "PDK_ROOT=/pdk" \
  --entrypoint bash \
  tt-test:local -lc '
    set -uo pipefail
    cd /work/test
    cp /work/test/gate_level_netlist.v /tmp/gl-netlist.v
    rm -f tb.vcd tb.fst results.xml
    make clean
    GATES=yes make PDK_ROOT=/pdk
    echo
    echo "=== the results ==="
    python3 -m cocotb_tools.check_results results.xml 2>&1 | tail -12
  '
