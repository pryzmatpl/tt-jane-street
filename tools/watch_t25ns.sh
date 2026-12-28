#!/usr/bin/env bash
# One-line state probe for the isolated 25 ns measurement run on the host.
#
# Reads the run directory of the isolated copy (NOT the shared tree's
# runs/wokwi, which still holds the 17 ns baseline) and prints the
# current step, the step count, whether the flow is alive, and the
# setup/hold violation counts if the final metrics exist.
#
# Written to be safe for a cron tick: no grep that can return 1, no
# pipefail turning "nothing matched" into a failed run.
set -uo pipefail

ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  piotro@172.17.0.1 'bash -s' <<'EOF' || echo "SSH_FAILED"
D=$HOME/.jaisiu/flow-reruns
R="$D/t25ns/runs/wokwi"

step=$(ls "$R" 2>/dev/null | grep -E '^[0-9]' | sort | tail -1)
steps=$(ls "$R" 2>/dev/null | grep -cE '^[0-9]')
alive=$(pgrep -fc 'run_ci_like_runner' 2>/dev/null || echo 0)
cont=$(docker ps --format '{{.Image}}' 2>/dev/null | grep -c 'librelane' || echo 0)
final=no; [ -f "$R/final/metrics.json" ] && final=yes

echo "t25ns step=${step:-none} steps=${steps:-0} alive=${alive:-0} flowcontainer=${cont:-0} final=${final}"

if [ "$final" = yes ]; then
  python3 - "$R/final/metrics.json" <<'PY'
import json,sys
m=json.load(open(sys.argv[1]))
for k in sorted(m):
    if k.startswith("timing__setup_vio__count") or k.startswith("timing__hold_vio__count") \
       or k.startswith("timing__setup__ws__corner:nom_slow") \
       or k.startswith("timing__setup__tns__corner:nom_slow"):
        print(f"  {k} = {m[k]}")
PY
fi
echo "  log: $(tail -c 200 "$D/t25ns-run.log" 2>/dev/null | tr '\n' ' ' | cut -c1-160)"
EOF
