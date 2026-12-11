#!/usr/bin/env bash
# Where is the flow right now, and what is it doing?
#
# The step directories under runs/<tag>/ are written by LibreLane as it goes,
# and the step's own .log file is opened when the step starts. A step with a
# 0-byte log is one that has STARTED but not yet flushed -- OpenROAD buffers
# its output. So "0 bytes" means "running", not "hung".
#
# The flow's stdout lives inside the container at /tmp/repro-<label>.log.
set -uo pipefail

WS=/home/piotro/.jaisiu/workspace
REPO="$WS/tt-jane-street"
TAG="${1:-wokwi}"

echo "=== steps present ==="
ls "$REPO/runs/$TAG" | grep -E '^[0-9]' | tail -6

echo
echo "=== step logs (size, mtime) ==="
for d in $(ls -dt "$REPO/runs/$TAG"/*/ 2>/dev/null | head -5); do
  for f in "$d"*.log; do
    [ -f "$f" ] || continue
    printf '%10s  %s  %s\n' "$(stat -c %s "$f")" "$(stat -c %y "$f" | cut -d. -f1)" "$(basename "$f")"
  done
done

echo
echo "=== the flow container: its stdout tail ==="
CID=$(docker ps --format '{{.ID}} {{.Image}}' | grep 'librelane/librelane' | head -1 | cut -d' ' -f1)
echo "container = ${CID:-none}"
if [ -n "$CID" ]; then
  docker exec "$CID" sh -c 'ls -t /tmp/repro-*.log 2>/dev/null | head -1' 2>&1
  docker exec "$CID" sh -c 'tail -c 3000 /tmp/repro-fix-*.log 2>/dev/null | tr -d "\000" | tail -22' 2>&1
fi

echo
echo "=== top CPU on the host ==="
ps -eo pid,etime,pcpu,comm --sort=-pcpu | head -6
