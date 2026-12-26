#!/usr/bin/env bash
# Build the CI-replica images on the host.
#
# Three layers, each FROM the previous:
#
#   tt-ci-repro:3.1.0rc1  the base: python 3.11, the EDA tools, LibreLane
#   tt-ci-repro:cairo     + the graphics libraries cairosvg needs
#   tt-ci-repro:full      + the docker CLI, so LibreLane's --dockerized
#                         mode can start the flow container from inside
#
# The build context is the repo root, because Dockerfile.ci-repro copies
# tt-support-tools/requirements.txt out of it.
set -uo pipefail

REPO=/home/piotro/.jaisiu/workspace/tt-jane-street
cd "$REPO" || exit 1

echo "=== context ==="
pwd
ls -la tools/Dockerfile.ci-repro tools/Dockerfile.cairo tools/Dockerfile.dockercli
ls -la tt-support-tools/requirements.txt

echo
echo "=== layer 1: base ==="
docker build \
  -f "$REPO/tools/Dockerfile.ci-repro" \
  -t tt-ci-repro:3.1.0rc1 \
  "$REPO" 2>&1 | tail -25
RC1=${PIPESTATUS[0]}
echo "layer 1 rc=$RC1"
[ "$RC1" -eq 0 ] || exit "$RC1"

echo
echo "=== layer 2: cairo ==="
docker build \
  -f "$REPO/tools/Dockerfile.cairo" \
  -t tt-ci-repro:cairo \
  "$REPO" 2>&1 | tail -15
RC2=${PIPESTATUS[0]}
echo "layer 2 rc=$RC2"
[ "$RC2" -eq 0 ] || exit "$RC2"

echo
echo "=== layer 3: docker cli ==="
docker build \
  -f "$REPO/tools/Dockerfile.dockercli" \
  -t tt-ci-repro:full \
  "$REPO" 2>&1 | tail -15
RC3=${PIPESTATUS[0]}
echo "layer 3 rc=$RC3"

echo
echo "=== images ==="
docker images --format '{{.Repository}}:{{.Tag}} {{.Size}}' | grep tt-ci || true
exit "$RC3"
