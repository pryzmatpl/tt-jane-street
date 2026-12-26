#!/usr/bin/env bash
# Build the local precheck image.
#
# The flow image already has KLayout 0.30.14 and magic-vlsi 8.3.706 --
# both of which the precheck needs -- and the klayout Python module.
# Only gdstk is missing. See tools/Dockerfile.precheck.
set -uo pipefail

REPO=/home/piotro/.jaisiu/workspace/tt-jane-street
cd "$REPO" || exit 1

docker build -f tools/Dockerfile.precheck -t tt-precheck:local . 2>&1 | tail -25
echo "=== the images ==="
docker images --format '{{.Repository}}:{{.Tag}} {{.Size}}' | grep tt-precheck
