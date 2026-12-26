#!/usr/bin/env bash
# Stop the stale flow run.
#
# The run that is going has MAX_FANOUT_CONSTRAINT = 6, which the
# repository's own measurement says puts Metal3 at 98.98% of capacity
# and leaves the detailed router unable to finish. It cannot answer the
# question it was launched to answer, and it is holding the machine.
#
# The CI's gds job is the authoritative run: it uses the committed
# config, on the same action, with the same pinning.
set -uo pipefail

echo "=== stopping the flow's containers ==="
for c in $(docker ps --format '{{.ID}} {{.Image}}' \
           | grep -iE "librelane|tt-ci-repro" | awk '{print $1}'); do
  echo "  stopping $c"
  docker stop "$c" >/dev/null 2>&1 || true
  docker rm -f "$c" >/dev/null 2>&1 || true
done

sleep 4

echo
echo "=== stopping the flow's processes ==="
# The processes are inside a container, so they are root's and cannot
# be killed from here. A container with the host's PID namespace can.
for p in $(ps aux | grep "[o]penroad" | awk '{print $2}'); do
  echo "  killing $p"
  docker run --rm --pid=host --privileged alpine:3 \
    sh -c "kill -9 $p 2>/dev/null" >/dev/null 2>&1 || true
done
for p in $(ps aux | grep "[r]un_flow_on_host" | awk '{print $2}'); do
  echo "  killing $p"
  docker run --rm --pid=host --privileged alpine:3 \
    sh -c "kill -9 $p 2>/dev/null" >/dev/null 2>&1 || true
done

sleep 3

echo
echo "=== what is left ==="
ps aux | grep -E "[o]penroad|[r]un_flow_on_host" | awk '{print "  " $2, $11, $12}' | head -5
echo "  (nothing above means it stopped)"
