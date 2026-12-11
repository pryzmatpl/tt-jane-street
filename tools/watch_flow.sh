#!/usr/bin/env bash
# Watch the Jane Street flow on the host, and report when a step changes.
#
# The flow's steps are directories under runs/<tag>/, and a step's own log
# is written as the step runs. So the thing to watch is the NAME of the
# last step directory, and the size of the DRT's log when the DRT is the
# step -- because the detailed router writes nothing at all until its
# iteration completes.
set -uo pipefail

SSH="ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes
  piotro@172.17.0.1"

TAG="${TAG:-wokwi}"
LAST=""
while true; do
  OUT=$($SSH "R=/home/piotro/.jaisiu/workspace/tt-jane-street/runs/$TAG;
    step=\$(ls \$R 2>/dev/null | grep -E '^[0-9]' | tail -1);
    log=\$(ls -la \$R/\$step/*.log 2>/dev/null | tail -1 | awk '{print \$5}');
    proc=\$(ps -eo etime,pcpu,comm --sort=-pcpu | grep -E 'openroad|klayout' | head -2 | tr '\n' ';');
    echo \"\$step|\$log|\$proc\"" 2>&1 | tr -d '\r')
  NOW=$(date -u +%H:%M:%S)
  if [ "$OUT" != "$LAST" ]; then
    echo "[$NOW] $OUT"
    LAST="$OUT"
  else
    echo "[$NOW] (unchanged) $OUT"
  fi
  sleep 120
done
