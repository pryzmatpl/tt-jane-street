#!/usr/bin/env bash
# Wait for the precheck and the local flow to finish, and report both.
#
# Both are long: the precheck's DRC takes about an hour and a half on
# a 64 MB GDS, and the flow takes about four hours.
#
# This polls both and writes a summary, so the waiting is one thing
# rather than a sequence of polls.
set -uo pipefail

PRECHECK_LOG=/tmp/precheck-watch.log
FLOW_DIR=/home/piotro/.jaisiu/workspace/tt-jane-street/runs/wokwi

echo "=== watching the precheck and the local flow ===" | tee -a "$PRECHECK_LOG"
date -u | tee -a "$PRECHECK_LOG"

for i in $(seq 1 200); do
  sleep 60

  # The precheck.
  if docker ps --format '{{.Names}}' | grep -q precheck-run; then
    LAST=$(docker logs precheck-run 2>&1 | grep -viE "Memory Usage|Executing rule" | tail -1)
  else
    LAST="(the precheck container is gone)"
  fi

  # The flow: the last step directory.
  STEP=$(ls "$FLOW_DIR" 2>/dev/null | grep -E '^[0-9]+' | tail -1)

  # The CI's gds job.
  CI=$(curl -sL "https://api.github.com/repos/pryzmatpl/tt-jane-street/actions/runs/51965227574" 2>/dev/null \
       | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['status'], d['conclusion'])" 2>/dev/null)

  echo "$(date -u +%H:%M:%S)  flow=$STEP  ci=$CI  precheck: $LAST" | tee -a "$PRECHECK_LOG"

  # Stop when the precheck is done AND the flow has produced a GDS.
  if ! docker ps --format '{{.Names}}' | grep -q precheck-run; then
    echo "=== the precheck is DONE ===" | tee -a "$PRECHECK_LOG"
    docker logs precheck-run 2>&1 | grep -E "^\|" | tee -a "$PRECHECK_LOG"
    break
  fi
done

echo "=== the flow's last step ===" | tee -a "$PRECHECK_LOG"
ls "$FLOW_DIR" 2>/dev/null | grep -E '^[0-9]+' | tail -3 | tee -a "$PRECHECK_LOG"
