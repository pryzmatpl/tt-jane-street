#!/usr/bin/env bash
# Clone the repository fresh and run the tests, the way a judge would.
#
# THE POINT
#
# Everything in this repository has been checked in a working tree
# that has been used for a hundred runs: it has run output in it, a
# copied-in netlist, and files the CI's jobs create. A judge clones it
# and runs the tests, and that is a DIFFERENT tree.
#
# So this clones it into a scratch directory and runs the test job's
# command there. If something only works because of a leftover file,
# this is where it shows up.
set -uo pipefail

REPO="${REPO:-https://github.com/pryzmatpl/tt-jane-street.git}"
WORK=/tmp/tt-jane-street-clean
PDK_ROOT="${PDK_ROOT:-/home/piotro/.jaisiu/workspace/tt-pdk-ci}"

echo "=== cloning ==="
rm -rf "$WORK"
git clone --depth 1 "$REPO" "$WORK" 2>&1 | tail -3
cd "$WORK" || exit 1

echo
echo "=== what is in the clone ==="
git log --oneline -1
echo "  the working tree:"
git status --short | head -5
echo "  (nothing above means it is clean)"
echo "  the size:"
du -sh . 2>/dev/null | tail -1

echo
echo "=== the test job's command ==="
docker run --rm \
  -v "$WORK:/work" -w /work \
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
