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
# --no-cache: the image is built from the flow image and the tool setup
# scripts, and a cached layer from an earlier attempt is exactly what
# makes a stale image look like a working one.
docker build --no-cache -f "$REPO/tools/Dockerfile.gltest" -t "$IMAGE" "$REPO" 2>&1 | tail -12
docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "IMAGE BUILD FAILED"; exit 1; }

echo
echo "=== run it ==="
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
    command -v sed
    cd "$REPO/test" || exit 1
    rm -rf sim_build results.xml
    make clean >/dev/null 2>&1
    export PYTHONPATH="$REPO/test:${PYTHONPATH:-}"
    CM="$(python3 "$REPO/test/cocotb_makefiles.py")"
    echo "cocotb makefile: $CM"
    SRC_FILES="$(grep -m1 "^VERILOG_SOURCES" "$CM/Makefile.sim" | sed "s/^[^:]*://" | tr -d "\"")"
    echo "sources: $SRC_FILES"
    make -f "$CM/Makefile.sim" \
        SIM=icarus TOPLEVEL_LANG=verilog \
        VERILOG_SOURCES="$SRC_FILES" \
        TOPLEVEL="'"$TOP"'_cocotb" MODULE=test \
        COMPILE_ARGS="-g2012" 2>&1 | tail -45
    echo "MAKE_RC=${PIPESTATUS[0]}"
    echo "--- the result ---"
    if [ -f results.xml ]; then
      python3 "$REPO/test/check_results.py" results.xml
      echo "CHECK_RC=$?"
    else
      echo "NO results.xml"
    fi
  '
