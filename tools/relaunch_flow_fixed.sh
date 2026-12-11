#!/usr/bin/env bash
# Re-run the Jane Street flow on the host.
#
# The config that is live now (commit 8b4fdc3):
#   - CTS_SINK_CLUSTERING_ENABLE back ON, because OpenROAD's automatic
#     clustering was MEASURED to make the congestion worse: Metal3
#     94.47% -> 95.65%, total 83.32% -> 84.82%, 898 more congestion
#     units, 926 more clock nets. See docs/CLUSTERING.md.
#   - RUN_POST_GRT_DESIGN_REPAIR ON, with GRT_DESIGN_REPAIR_MAX_WIRE_LENGTH
#     at 50000 um -- set against the guide's measured span distribution.
#     The old 200 um was below the span of EVERY net in the design (the
#     median net spans 19,440 um and carries 72,929 um of wire), so it
#     selected nothing usable. See docs/WIRELENGTH.md.
#
# The run tag is a stamp, so each run gets its own directory and none of
# them overwrites another's artefacts.
set -uo pipefail

HOST=/home/piotro/.jaisiu/workspace/tt-jane-street
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOG="/tmp/repro-fix-${STAMP}.log"

ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  piotro@172.17.0.1 "cd ${HOST} && nohup bash tools/run_flow_on_host.sh fix-${STAMP} > ${LOG} 2>&1 & echo launched pid=\$!" 2>&1

echo "LOG=${LOG}"
