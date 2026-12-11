#!/usr/bin/env bash
# Report the state of the long-running host jobs.
#
# The precheck's connectivity derivation is the heavy step and it prints
# nothing while it works, so "is it alive or hung?" is a real question and
# this answers it: the process CPU TIME advancing is the evidence.
set -uo pipefail

echo "=== load ==="
uptime

echo "=== top CPU consumers ==="
top -bn1 | head -14 | tail -8

echo "=== job containers ==="
docker ps --format "{{.Names}} | {{.RunningFor}}"

echo "=== the flow's current step ==="
ls /home/piotro/.jaisiu/workspace/tt-jane-street/runs/wokwi/ 2>/dev/null | grep -E "^[0-9]" | tail -3

echo "=== the precheck's log tail ==="
docker logs --tail 2 precheck-js-run 2>&1 | cut -c1-110

echo "=== disk ==="
df -h / | tail -1
