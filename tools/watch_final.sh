#!/usr/bin/env bash
# Wait for the local flow's GDS and the CI's gds job, and report.
#
# The detailed router on a 1724 x 710 um die takes about an hour and a
# half, and the CI's flow takes about three and a half. So this is a
# long wait, and it is better as one job than as a series of polls.
set -uo pipefail

FLOW_DIR=/home/piotro/.jaisiu/workspace/tt-jane-street/runs/wokwi
LOG=/tmp/final-watch.log
GDS="$FLOW_DIR/final/gds/tt_um_jane_street.gds"

echo "=== waiting for the GDS and the CI ===" | tee -a "$LOG"
date -u | tee -a "$LOG"

for i in $(seq 1 200); do
  sleep 60

  STEP=$(ls "$FLOW_DIR" 2>/dev/null | grep -E '^[0-9]+' | tail -1)
  GDS_OK=no
  [ -f "$GDS" ] && GDS_OK=yes

  CI=$(curl -sL "https://api.github.com/repos/pryzmatpl/tt-jane-street/actions/runs?per_page=6" 2>/dev/null \
       | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    out=[]
    for r in d.get('workflow_runs',[])[:6]:
        out.append(f\"{r['name']}:{r['status']}/{r['conclusion']}\")
    print(' '.join(out))
except Exception:
    print('(unreadable)')
" 2>/dev/null)

  echo "$(date -u +%H:%M:%S)  step=$STEP  gds=$GDS_OK  ci: $CI" | tee -a "$LOG"

  if [ "$GDS_OK" = yes ]; then
    echo "=== THE FLOW PRODUCED A GDS ===" | tee -a "$LOG"
    ls -la "$GDS" | tee -a "$LOG"
    break
  fi
done

echo "=== the flow's last steps ===" | tee -a "$LOG"
ls "$FLOW_DIR" 2>/dev/null | grep -E '^[0-9]+' | tail -6 | tee -a "$LOG"
