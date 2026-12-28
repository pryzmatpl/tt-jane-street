#!/usr/bin/env bash
# Host-side launcher for the isolated 25 ns measurement run.
#
# Everything resolves relative to this script's own directory, so the
# caller never has to pass a path through. The gateway rewrites
# /home/piotro/... to /home/node/... in commands, so no absolute host
# path is embedded in the invocation at all.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DST="$HERE/t25ns"
LOG="$HERE/t25ns-run.log"

echo "=== launcher start $(date -u +%FT%TZ) ==="
echo "DST=$DST"
echo "LOG=$LOG"

cd "$DST" || exit 1
nohup bash "$HERE/launch.sh" > "$LOG" 2>&1 &
echo "LAUNCHED pid=$!"
sleep 40
echo "=== first 60 lines of the run log ==="
head -60 "$LOG"
