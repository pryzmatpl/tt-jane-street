#!/usr/bin/env bash
# Run the CI's test job, step for step.
#
# The CI does:
#
#   cd test
#   make clean
#   make TOOLS_REF=../tt-support-tools PDK_ROOT=/home/runner/pdk
#   python -m cocotb_tools.check_results results.xml
#
# and then uploads test/results.xml, test/tb.fst and test/output/.
#
# The difference from tools/run_tests_local.sh is that this runs
# `make` -- the CI's actual entry point -- so a failure in the
# Makefile itself is caught. The flow image has no make, so make comes
# from nix.
#
# The PDK is the one the CI installs: ciel's version tree, which is
# where libs.ref/sg13cmos5l_stdcell/lef/sg13cmos5l_stdcell.lef lives
# with the SITE definition the power-pin guard reads.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE="${IMAGE:-tt-test:local}"

WS="$(dirname "$REPO")"
PDK_VER="${PDK_VER:-$(ls -d "$WS"/tt-pdk-ci/ciel/ihp-sg13/versions/*/ 2>/dev/null | head -1)}"

echo "=== the PDK the CI would install ==="
echo "  $PDK_VER"

echo
echo "=== running the CI's test job ==="
docker run --rm \
  -v "$REPO:/work" -w /work \
  -v "$PDK_VER:/pdk" \
  -e "PDK_ROOT=/pdk" \
  --entrypoint bash \
  "$IMAGE" -lc '
    set -uo pipefail
    cd /work/test
    rm -f results.xml
    make clean
    make TOOLS_REF=../tt-support-tools PDK_ROOT=/pdk
    echo
    echo "=== the cocotb results ==="
    python3 -m cocotb_tools.check_results results.xml 2>&1 | tail -10
    echo "results.xml: $(test -f results.xml && echo present || echo MISSING)"
  '
