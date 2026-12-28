#!/usr/bin/env bash
# Wait for the nextpnr run to produce a .fasm (or die), then report.
# Usage: await-fpga.sh <log> <fasm_dir> [max_seconds]
set -uo pipefail

LOG="${1:?log}"
DIR="${2:?fasm dir}"
MAX="${3:-7200}"
DEADLINE=$(( $(date +%s) + MAX ))

while [ "$(date +%s)" -lt "$DEADLINE" ]; do
  if [ -f "$DIR/jane.fasm" ]; then
    echo "[$(date -u +%H:%M:%S)] FASM EXISTS -- the routing completed"
    ls -la "$DIR"
    tail -25 "$LOG"
    exit 0
  fi
  if ! pgrep -f "oxc7/libexec/nextpnr" > /dev/null 2>&1; then
    echo "[$(date -u +%H:%M:%S)] nextpnr is GONE and there is no .fasm -- it died"
    tail -40 "$LOG"
    exit 1
  fi
  echo "[$(date -u +%H:%M:%S)] still routing: $(tail -1 "$LOG" 2>/dev/null)"
  sleep 60
done
echo "[$(date -u +%H:%M:%S)] TIMED OUT waiting for the .fasm"
tail -30 "$LOG"
exit 2
