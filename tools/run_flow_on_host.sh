#!/usr/bin/env bash
# Run the GDS flow on the HOST, exactly as CI does.
#
# Why on the host, and why with the docker socket:
#
#   LibreLane's --dockerized mode re-enters docker and mounts the CALLER'S
#   cwd into the flow container. The mount source is resolved by the DAEMON,
#   not by the calling process. So the repo must be mounted at its HOST path
#   (/home/piotro/.jaisiu/workspace/...) and the runner must work at that
#   same path, or the flow container gets the wrong tree and fails with
#   "Directory 'runs/wokwi' does not exist".
#
#   The runner image tt-ci-repro:full reproduces the CI toolchain exactly:
#   no native yosys (only yowasp-yosys, which does not deadlock on
#   LibreLane's undrained pipe), librelane 3.1.0rc1, and the docker CLI so
#   it can start the flow container. See docs/LOCAL-RUN.md.
#
# The host also has the 24 GiB AMD GPU and the full 110 GiB of RAM, which
# matters for a detailed-routing step running above 100% layer utilisation.
#
# This is the "current HEAD" reference run: does the tree as committed today
# produce a closed, DRC-clean GDS?

set -uo pipefail

WS=/home/piotro/.jaisiu/workspace
REPO="$WS/tt-jane-street"
PDK="$WS/tt-pdk-ci"
LABEL="${1:-host}"

# The runner must work at the HOST path so the nested flow container mounts
# the same tree. The repo path must be identical inside and outside.
docker run --rm \
  -v "$REPO:$REPO" \
  -v "$PDK:$PDK" \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -w "$REPO" \
  --entrypoint bash tt-ci-repro:full \
  "$REPO/tools/run_ci_like_runner.sh" "$LABEL"
