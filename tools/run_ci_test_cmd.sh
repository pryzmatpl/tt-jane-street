#!/usr/bin/env bash
# Run the CI's test job's command, locally.
#
# The CI does:
#
#   cd test
#   make clean
#   make TOOLS_REF=../tt-support-tools PDK_ROOT=/home/runner/pdk
#   python -m cocotb_tools.check_results results.xml
#
# This runs exactly that, with the PDK where it is here.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
PDK_ROOT="${PDK_ROOT:-/home/piotro/.jaisiu/workspace/tt-pdk-ci}"

docker run --rm \
  -v "$REPO:/work" -w /work \
  -v "$PDK_ROOT:/pdk" \
  -e "PDK_ROOT=/pdk" \
  --entrypoint bash \
  tt-test:local -lc '
    set -uo pipefail
    cd /work/test
    rm -f results.xml
    make clean
    make TOOLS_REF=/work/tt-support-tools PDK_ROOT=/pdk
    echo "make rc=$?"
    echo
    echo "=== the cocotb results ==="
    python3 -m cocotb_tools.check_results results.xml 2>&1 | tail -8
  '
