#!/usr/bin/env bash
# watch_state.sh -- one-line state probe for the two long-running Jane Street jobs.
#
#   flow : the 10 um wire-cap probe flow run on the host (runs/wokwi)
#   fpga : the router1 retry of the FPGA build (fpga-jane-street/build/route1)
#
# Prints a compact report and exits 0 unless the ssh itself fails. Written for
# a cron tick: no grep that can return 1, no pipefail that turns "nothing
# matched" into a failed run.
set -uo pipefail

SSH="ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes
  piotro@172.17.0.1"

$SSH 'bash -s' <<'EOF' || echo "SSH_FAILED"
R=/home/piotro/.jaisiu/workspace/tt-jane-street/runs/wokwi
F=/home/piotro/.jaisiu/workspace/fpga-jane-street/build/route1

step=$(ls "$R" 2>/dev/null | grep -E '^[0-9]' | tail -1)
flow_alive=$(pgrep -fc 'run_flow_on_host' 2>/dev/null)
tt_alive=$(pgrep -fc 'tt_tool' 2>/dev/null)
steps=$(ls "$R" 2>/dev/null | grep -cE '^[0-9]')
final=no; [ -f "$R/final/metrics.json" ] && final=yes

echo "flow step=${step:-none} steps=${steps:-0} alive=${flow_alive:-0}/${tt_alive:-0} final=${final}"
if [ "$final" = yes ]; then
  python3 - "$R/final/metrics.json" <<'PY'
import json,sys
m=json.load(open(sys.argv[1]))
for k in sorted(m):
    if k.startswith('timing__setup_vio__count') or k=='timing__hold_vio__count' \
       or k.startswith('timing__hold_vio__count__'):
        print(f"  {k} = {m[k]}")
PY
fi
echo "  log: $(tail -c 160 "$R/flow.log" 2>/dev/null | tr '\n' ' ' | cut -c1-150)"

pnr_alive=$(pgrep -fc 'nextpnr' 2>/dev/null)
echo "fpga nextpnr_alive=${pnr_alive:-0} fasm=$([ -f "$F/jane.fasm" ] && echo yes || echo no) bit=$(ls /home/piotro/.jaisiu/workspace/fpga-jane-street/build/*.bit 2>/dev/null | wc -l)"
echo "  pnr: $(tail -1 "$F/nextpnr.log" 2>/dev/null | cut -c1-120)"
EOF
