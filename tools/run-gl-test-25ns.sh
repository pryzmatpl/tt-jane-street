#!/usr/bin/env bash
# Run the gate-level simulation against the SHIPPED 25 ns netlist.
#
# WHY THIS IS THE POINT
#
# The competition's FAQ says: "We strongly recommend gate-level
# simulation to catch design (and occasionally tool) errors." The CI's
# `gl_test` job has NEVER run on this repository -- it `needs: gds`, and
# the gds job is cancelled at GitHub Actions' 6-hour wall, so gl_test is
# skipped.
#
# So the gate-level test is run here, on the host, against the netlist
# that would actually be shipped: the 25 ns run's
# runs/wokwi/final/pnl/tt_um_jane_street.pnl.v.
#
# The netlist is COPIED over test/gate_level_netlist.v first -- exactly
# what the CI's gl_test job does ("cp tt_submission/*.v
# test/gate_level_netlist.v"), and what makes this a gate-level run of
# the shipped design rather than of an old one.
#
# IT USES THE REPOSITORY'S OWN TARGET, `make GATES=yes
# test-cocotb-gates`. That target already knows how to stage the PDK's
# cell models and patch them, how to find cocotb's Makefile.sim across
# cocotb versions, and how to run the check on results.xml. Reimplementing
# it here would be a second implementation that can disagree with the
# first -- and the first is the one CI runs.
set -uo pipefail

REPO=/home/piotro/.jaisiu/workspace/tt-jane-street
PDK=/home/piotro/.jaisiu/workspace/tt-pdk-ci
SRC=/home/piotro/.jaisiu/flow-reruns/t25ns/runs/wokwi/final
TOP=tt_um_jane_street
IMAGE=tt-gltest:local

echo "=== install the shipped netlist as the gate-level netlist ==="
cp "$SRC/pnl/$TOP.pnl.v" "$REPO/test/gate_level_netlist.v"
sha256sum "$REPO/test/gate_level_netlist.v"

echo
echo "=== build the gate-level image ==="
docker build --no-cache -f "$REPO/tools/Dockerfile.gltest" -t "$IMAGE" "$REPO" 2>&1 | tail -6
docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "IMAGE BUILD FAILED"; exit 1; }

echo
echo "=== run the repository's own gate-level target ==="
docker run --rm \
  -v "$REPO:$REPO" \
  -v "$PDK:$PDK" \
  -w "$REPO" \
  --entrypoint bash \
  -e "REPO=$REPO" \
  -e "PDK=$PDK" \
  "$IMAGE" -lc '
    set -uo pipefail
    echo "--- the tools ---"
    command -v iverilog
    command -v make
    echo "--- the PDK the cell models come from ---"
    export PDK_ROOT="$PDK"
    ls "$PDK_ROOT" | head -3
    cd "$REPO" || exit 1
    rm -rf test/sim_build test/results.xml
    make -C test GATES=yes test-cocotb-gates 2>&1 | tail -60
    echo "MAKE_RC=${PIPESTATUS[0]}"
    echo "--- the result ---"
    if [ -f test/results.xml ]; then
      python3 test/check_results.py test/results.xml
      echo "CHECK_RC=$?"
    else
      echo "NO results.xml"
    fi
  '
