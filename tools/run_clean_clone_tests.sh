#!/usr/bin/env bash
# Run the clean clone's test suite and record the result.
#
# This is the check a judge effectively performs: a fresh clone, the
# CI's test command, in that tree. It is run in the background because
# the container build takes a few minutes.
set -uo pipefail

ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  piotro@host.docker.internal '
    cd /tmp/tt-jane-street-clean/test || exit 1
    make clean >/dev/null 2>&1
    docker run --rm \
      -v /tmp/tt-jane-street-clean:/work -w /work/test \
      -v /home/piotro/.jaisiu/workspace/tt-pdk-ci:/pdk \
      -e PDK_ROOT=/pdk \
      --entrypoint bash tt-test:local -lc "
        cd /work/test &&
        make TOOLS_REF=/work/tt-support-tools PDK_ROOT=/pdk
      " > /tmp/cocotb-run.log 2>&1
    echo "make rc=$?"
    echo
    echo "=== the last 40 lines ==="
    tail -40 /tmp/cocotb-run.log
    echo
    echo "=== results.xml ==="
    ls -la /tmp/tt-jane-street-clean/test/results.xml 2>&1 | tail -2
    echo
    echo "=== the cocotb result summary ==="
    docker run --rm -v /tmp/tt-jane-street-clean:/work -w /work/test \
      --entrypoint bash tt-test:local -lc "
        cd /work/test &&
        python3 -m cocotb_tools.check_results results.xml 2>&1 | tail -12
      "
  ' > /tmp/clean-clone-test.log 2>&1

echo "=== done, log at /tmp/clean-clone-test.log ==="
