#!/usr/bin/env bash
# Run the gate-level simulation inside the CI-repro image, which has the
# simulator and the PDK available.
#
# The host has no simulator of its own, but the CI-repro image has the
# whole toolchain -- so the simulation runs there, against the netlist and
# the cell models, with the repo mounted at its host path.
#
# The release tree is mounted too, because the RELEASED netlist is a
# different file from the one a run in progress produces, and comparing the
# two is the point.
#
# usage: run_gate_level_sim_on_host.sh [netlist-path]
set -uo pipefail

REPO=/home/piotro/.jaisiu/workspace/tt-jane-street
PDK=/home/piotro/.jaisiu/workspace/tt-pdk-ci
RELEASE=/home/piotro/.jaisiu/workspace/release
NETLIST_ARG="${1:-}"

echo "=== inside the image ==="
docker run --rm \
  -v "$REPO:$REPO" \
  -v "$PDK:$PDK" \
  -v "$RELEASE:$RELEASE" \
  -w "$REPO" \
  --entrypoint bash tt-ci-repro:gatesim \
  -lc '
    export PDK_ROOT="'"$PDK"'"
    if [ -n "'"$NETLIST_ARG"'" ]; then
      export GL_NETLIST="'"$NETLIST_ARG"'"
    fi
    bash '"$REPO"'/test/run_gate_level_sim.sh
  '
