#!/usr/bin/env bash
# The gateway's Docker daemon resolves a bind-mount SOURCE on ITS OWN host,
# not on the gateway's filesystem. So a path that exists in the gateway may
# not exist to the daemon, and the mount silently binds something else --
# or nothing.
#
# This asks the daemon what it actually has, and compares with what the
# gateway has. The Jane Street LVS work has to run on the HOST's daemon,
# where the workspace and the PDK both live.
set -uo pipefail

WS=/home/node/.jaisiu/workspace

echo "=== what the gateway has ==="
for p in "$WS/tt-jane-street-lvs" "$WS/tt-pdk-ci" "$WS/jaisiu"; do
  if [ -d "$p" ]; then echo "  present: $p"; else echo "  ABSENT : $p"; fi
done

echo
echo "=== what the daemon sees for the same paths ==="
docker run --rm --entrypoint sh -v "$WS/tt-jane-street-lvs:/work" -v "$WS/tt-pdk-ci:/pdk" \
  alpine:latest -c 'ls -la /work 2>&1 | head -6; echo "--- /pdk ---"; ls /pdk 2>&1 | head -4' 2>&1 | tail -16

echo
echo "=== the daemon's own view of the host filesystem ==="
docker run --rm --entrypoint sh -v /:/host:ro alpine:latest \
  -c 'ls /host 2>&1 | head -20; echo "--- the workspace ---"; ls /host/home/node/.jaisiu/workspace 2>&1 | head -8' 2>&1 | tail -30
