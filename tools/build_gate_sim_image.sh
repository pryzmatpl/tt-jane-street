#!/usr/bin/env bash
# Build a CI-repro image variant that also carries a Verilog simulator.
#
# tt-ci-repro:full deliberately has NO native yosys (it uses yowasp-yosys,
# because LibreLane's create_blackbox_model deadlocks on an undrained pipe
# with a native yosys) and it does not carry a Verilog simulator either.
#
# The gate-level simulation needs one. Adding iverilog here does NOT
# reintroduce the deadlock: that deadlock is in yosys, not in the
# simulator, and the flow's yosys is still yowasp-yosys.
set -uo pipefail

REPO=/home/piotro/.jaisiu/workspace/tt-jane-street
cd "$REPO" || exit 1

cat > /tmp/Dockerfile.gate-sim <<'EOF'
FROM tt-ci-repro:full
# iverilog for the gate-level simulation. The RTL test needs nothing but
# the source; the gate-level test needs a simulator, and the CI-repro image
# has none.
RUN apt-get update && apt-get install -y --no-install-recommends iverilog \
    && rm -rf /var/lib/apt/lists/*
EOF

echo "=== building tt-ci-repro:gatesim ==="
docker build -f /tmp/Dockerfile.gate-sim -t tt-ci-repro:gatesim "$REPO" 2>&1 | tail -12
echo "=== image ==="
docker images tt-ci-repro:gatesim --format "{{.Repository}}:{{.Tag}} {{.ID}}"
