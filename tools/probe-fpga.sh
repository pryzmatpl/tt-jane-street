#!/usr/bin/env bash
# Probe the FPGA front on the host.
set -uo pipefail
SSH="ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  -o ConnectTimeout=10 piotro@172.17.0.1"

$SSH 'bash -s' <<'REMOTE'
B=/home/piotro/.jaisiu/workspace/fpga-jane-street/build
echo "=== now ==="; date -u +%H:%M:%S
echo "=== route1 dir ==="; ls -la --time-style=+%H:%M "$B/route1/" 2>&1 | head -12
echo "=== nextpnr log tail ==="; tail -5 "$B/route1/nextpnr.log" 2>&1
echo "=== log mtime/size ==="; stat -c "%y %s" "$B/route1/nextpnr.log" 2>&1
echo "=== proc ==="; ps -eo pid,etime,time,%cpu,rss,stat,cmd | grep nextpnr-xilinx | grep -v grep | head -3
echo "=== artefacts ==="; ls -la "$B"/route1/*.fasm "$B"/*.bit "$B"/*.fasm 2>&1 | head -6
REMOTE
