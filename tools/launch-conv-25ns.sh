#!/usr/bin/env bash
# The CONVERGING 25 ns run: the config of commit 213a16a -- the one DRT
# converged on per docs/BUILD-COMPLETES.md -- with the competition-legal
# 25 ns clock and the FIXED src/pio.sv (sha 9d31fc08).
#
# Run on the host, detached:
#   nohup setsid /home/piotro/.jaisiu/flow-reruns/launch-conv.sh >/dev/null 2>&1 &
set -uo pipefail

FR=/home/piotro/.jaisiu/flow-reruns
DST=$FR/t25ns-conv
PDK=/home/piotro/.jaisiu/workspace/tt-pdk-ci

docker run --rm \
  --name t25ns-conv \
  --memory 40g --memory-swap 56g \
  -v "$DST:$DST" \
  -v "$PDK:$PDK" \
  -v /var/run/docker.sock:/var/run/docker.sock \
  -e HOST_REPO="$DST" \
  -e HOST_PDK="$PDK" \
  -w "$DST" \
  --entrypoint bash tt-ci-repro:full \
  "$DST/tools/run_ci_like_runner.sh" conv \
  > "$FR/t25ns-conv-launch.log" 2>&1

echo "=== CONV FLOW EXIT: $? ===" >> "$FR/t25ns-conv-launch.log"
