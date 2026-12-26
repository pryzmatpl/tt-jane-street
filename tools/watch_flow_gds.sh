#!/usr/bin/env bash
# Wait for the local flow run to produce a GDS, and report the verdict.
#
# The flow's last steps are the ones that answer the competition's
# question: the final STA (setup and hold at every corner), the DRC,
# and the GDS stream-out. This waits for them and then reports.
set -uo pipefail

FLOW_DIR=/home/piotro/.jaisiu/workspace/tt-jane-street/runs/wokwi
LOG=/tmp/flow-watch.log

echo "=== watching the flow for a GDS ===" | tee -a "$LOG"
date -u | tee -a "$LOG"

for i in $(seq 1 240); do
  sleep 60

  STEP=$(ls "$FLOW_DIR" 2>/dev/null | grep -E '^[0-9]+' | tail -1)
  GDS="$FLOW_DIR/final/gds/tt_um_jane_street.gds"

  echo "$(date -u +%H:%M:%S)  step=$STEP  gds=$(test -f "$GDS" && echo yes || echo no)" | tee -a "$LOG"

  if [ -f "$GDS" ]; then
    echo "=== THE FLOW PRODUCED A GDS ===" | tee -a "$LOG"
    ls -la "$GDS" | tee -a "$LOG"
    break
  fi

  # If the flow has died, say so rather than waiting for the timeout.
  if ! ps aux | grep -q "[o]penroad"; then
    if [ "$STEP" != "46-openroad-detailedrouting" ]; then
      echo "=== the flow is no longer running, and the last step was $STEP ===" | tee -a "$LOG"
      break
    fi
  fi
done

echo "=== the last steps ===" | tee -a "$LOG"
ls "$FLOW_DIR" 2>/dev/null | grep -E '^[0-9]+' | tail -5 | tee -a "$LOG"
