#!/usr/bin/env bash
# Launch the tt-ci-repro GDS flow on the ISOLATED 25 ns measurement copy.
#
# Why an isolated copy instead of the shared tree:
#   - tt_tool's harden() does shutil.rmtree("runs/wokwi"), which would
#     destroy the 17 ns baseline metrics (runs/wokwi/final/metrics.json)
#     that the plan's ground truth is quoted from.
#   - src/config.json in the shared tree is owned by a different unit
#     (the CLOCK_PERIOD relaxation unit), so this copy carries the 25 ns
#     setting instead of the shared file.
#   - The copy is byte-identical to pryzmatpl/tt-jane-street @ d900a24
#     apart from CLOCK_PERIOD.
#
# The runner (tools/run_ci_like_runner.sh) is the CI-equivalent script:
# it re-creates the user config, merges it, and runs LibreLane
# --dockerized exactly as .github/workflows/gds.yaml does.
#
# PATH RULES (docs/LOCAL-RUN.md:80-91 -- both are load-bearing):
#   1. The `docker -v` source path is resolved by the HOST daemon. The
#      gateway container sees /home/node/...; the host sees
#      /home/piotro/.... Mounting the gateway path gives the container
#      an empty directory.
#   2. The repo path must be the SAME inside and outside. LibreLane
#      mounts the caller's working directory into the nested flow
#      container; the daemon resolves it on the host. If the runner
#      works in /work but the daemon resolves that to the host's /work,
#      the flow container gets the wrong tree and fails with
#      "Directory 'runs/wokwi' does not exist".
#
# Rule 2 is why HOST_REPO is passed IN with -e: the runner defaults it to
# the shared tree's path, which is not mounted here, so it would fall
# back to REPO=/work and fail exactly as described above.
set -uo pipefail

DST=/home/piotro/.jaisiu/flow-reruns/t25ns
PDK=/home/piotro/.jaisiu/workspace/tt-pdk-ci

docker run --rm \
  -v "$DST:$DST" \
  -v "$PDK:$PDK" \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -e HOST_REPO="$DST" \
  -e HOST_PDK="$PDK" \
  -w "$DST" \
  --entrypoint bash tt-ci-repro:full \
  "$DST/tools/run_ci_like_runner.sh" t25ns

echo "=== RUNNER EXIT: $? ==="
