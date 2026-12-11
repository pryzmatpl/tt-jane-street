#!/usr/bin/env bash
# Run the GPU planner on the real design and summarise the plan.
#
# The plan's assignment array is one entry per net -- 55,135 of them -- so
# the summary is what a reader wants: the per-layer usage, the worst layer,
# and whether anything was left unassigned.
set -uo pipefail

WS=/home/node/.jaisiu/workspace
REPO="$WS/tt-jane-street"
HOST_REPO=/home/piotro/.jaisiu/workspace/tt-jane-street
IMG=photonip-gpu-router:rocm

echo "=== plan on the GPU ==="
timeout 900 ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  piotro@172.17.0.1 "docker run --rm --device=/dev/kfd --device=/dev/dri \
    --security-opt seccomp=unconfined \
    -v $HOST_REPO/gpu:/work \
    --entrypoint /router/build/gpu-router $IMG plan /work/route-job.json" \
  > "$REPO/gpu/plan.json" 2>"$REPO/gpu/plan.err"
echo "exit: $?"
head -3 "$REPO/gpu/plan.err" 2>/dev/null

echo
echo "=== the summary ==="
python3 - "$REPO/gpu/plan.json" <<'PY'
import json, sys
raw = open(sys.argv[1]).read()
start = raw.find("{")
if start < 0:
    print("no JSON in the output")
    print(raw[:500])
    raise SystemExit(1)
p = json.loads(raw[start:])
for key in ("schemaVersion", "backend", "iterations", "unassignedNets",
            "worstLayer", "worstLayerUsage", "perLayerUsage"):
    print(f"  {key}: {p.get(key)}")
print(f"  assignment entries: {len(p.get('assignment', []))}")
PY
