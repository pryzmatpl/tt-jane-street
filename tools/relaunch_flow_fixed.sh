#!/usr/bin/env bash
# Re-run the Jane Street flow on the host with the FIXED config (no post-GRT
# repair, plus the CTS clustering omission).
#
# The previous run was the control: it used the regressed config and died at
# detailed routing with Metal3 stuck at 103.39% and a 0-byte DRT log. This run
# uses d339d2f, which removed RUN_POST_GRT_DESIGN_REPAIR and
# GRT_DESIGN_REPAIR_MAX_WIRE_LENGTH, and added the CTS sink-clustering
# omission that OpenROAD's own docs recommend for congested designs.
set -uo pipefail

HOST=/home/piotro/.jaisiu/workspace/tt-jane-street
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOG="/tmp/repro-fix-${STAMP}.log"

ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  piotro@172.17.0.1 "cd ${HOST} && nohup bash tools/run_flow_on_host.sh fix-${STAMP} > ${LOG} 2>&1 & echo launched pid=\$!" 2>&1

echo "LOG=${LOG}"
