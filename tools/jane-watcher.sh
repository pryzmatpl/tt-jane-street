#!/usr/bin/env bash
# jane-watcher.sh -- state probe a cron tick runs. Always exits 0.
#
# Two long-running jobs, both on prizm (piotro@172.17.0.1):
#   flow : tt-jane-street 10 um wire-cap probe flow   (runs/wokwi)
#   fpga : fpga-jane-street router1 retry              (build/route1)
#
# It prints one compact block. A cron tick reads it and decides what to do:
#   FLOW_FINAL=yes -> metrics.json exists; read the timing/hold numbers
#   FLOW_ALIVE=yes -> the flow is still running
#   PNR_ALIVE=yes  -> router1 is still running
#   FASM=yes       -> router1 finished; run fasm2frames + xc7frames2bit
set -uo pipefail

SSH="ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes
  piotro@172.17.0.1"

$SSH 'bash -s' <<'EOF' || echo "SSH_FAILED"
R=/home/piotro/.jaisiu/workspace/tt-jane-street/runs/wokwi
F=/home/piotro/.jaisiu/workspace/fpga-jane-street/build/route1

step=$(ls "$R" 2>/dev/null | grep -E '^[0-9]' | tail -1)
steps=$(ls "$R" 2>/dev/null | grep -cE '^[0-9]')
flow_alive=$(pgrep -fc 'run_flow_on_host' 2>/dev/null)
final=no; [ -f "$R/final/metrics.json" ] && final=yes

echo "step=${step:-none}"
echo "steps=${steps:-0}"
echo "FLOW_FINAL=${final}"
echo "FLOW_ALIVE=$([ "${flow_alive:-0}" -gt 0 ] && echo yes || echo no)"
echo "log=$(tail -c 140 "$R/flow.log" 2>/dev/null | tr '\n' ' ' | cut -c1-140)"

pnr_alive=$(pgrep -fc 'nextpnr' 2>/dev/null)
echo "PNR_ALIVE=$([ "${pnr_alive:-0}" -gt 0 ] && echo yes || echo no)"
echo "FASM=$([ -f "$F/jane.fasm" ] && echo yes || echo no)"
echo "BIT=$(ls /home/piotro/.jaisiu/workspace/fpga-jane-street/build/*.bit 2>/dev/null | wc -l)"
echo "pnr=$(tail -1 "$F/nextpnr.log" 2>/dev/null | cut -c1-140)"
EOF
exit 0
