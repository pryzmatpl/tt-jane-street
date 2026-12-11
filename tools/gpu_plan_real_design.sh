#!/usr/bin/env bash
# The GPU router against the Jane Street design's own routing.
#
# ## The question
#
# OpenROAD's global router put Metal3 at 103.39% and the detailed router
# then died with "Guide is not connected to design". The question the GPU
# planner answers is narrow and measurable:
#
#   given the demand this design actually has, is there a layer assignment
#   that puts every layer under its capacity?
#
# ## The measurement, and why it is like-for-like
#
# The guide records GEOMETRY, and OpenROAD's congestion report records its
# own track allocation. They are different quantities -- the implied unit
# differs per layer -- so they cannot be compared directly.
#
# So both sides are measured the same way: the total demand per layer, in
# tracks, from the guide's own segments at the PDK's own pitch. That is the
# guide's balance (what OpenROAD chose), and the plan's balance (what the
# GPU chose). Both in tracks, both from the same geometry.
#
# A plan that balances better than the guide is a real result: it says a
# different layer assignment fits. A plan that does not is also a real
# result: it says the congestion is not in the ASSIGNMENT, and the design
# has to change.
set -uo pipefail

WS=/home/node/.jaisiu/workspace
REPO="$WS/tt-jane-street"
HOST_REPO=/home/piotro/.jaisiu/workspace/tt-jane-street
IMG=photonip-gpu-router:rocm

echo "=== the job ==="
python3 "$REPO/tools/build_guide_job.py" "$REPO/gpu/after_grt.guide" \
  "$REPO/gpu/route-job.json" 2>&1 | tail -12

echo
echo "=== plan on the GPU ==="
scp -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  "$REPO/gpu/route-job.json" piotro@172.17.0.1:"$HOST_REPO/gpu/route-job.json" 2>&1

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
echo "=== the guide's balance against the plan's ==="
python3 - "$REPO/gpu/plan.json" "$REPO/gpu/route-job.json" <<'PY'
import json, sys
raw = open(sys.argv[1]).read()
start = raw.find("{")
if start < 0:
    print("no JSON in the output")
    print(raw[:600])
    raise SystemExit(1)
plan = json.loads(raw[start:])
job = json.load(open(sys.argv[2]))
layers = job["layers"]
capacity = job["layerCapacity"]

print(f"  iterations      : {plan.get('iterations')}")
print(f"  unassigned nets : {plan.get('unassignedNets')}")
print()
usage = plan.get("perLayerUsage", [])
total_guide = sum(capacity) or 1.0
total_plan = sum(usage) or 1.0
print("  layer      guide demand   guide share   plan demand   plan share   shift")
for i, layer in enumerate(layers):
    g = capacity[i] if i < len(capacity) else 0.0
    p = usage[i] if i < len(usage) else 0.0
    gs = 100 * g / total_guide
    ps = 100 * p / total_plan
    print(f"  {layer:8} {g:>14.0f} {gs:>12.2f}% {p:>13.0f} {ps:>12.2f}% {ps-gs:>+7.2f}")

def worst(values):
    m = max(values) if values else 0.0
    t = sum(values) or 1.0
    return 100 * m / t

print()
print(f"  worst-layer share, the guide : {worst(capacity):.2f}%")
print(f"  worst-layer share, the plan  : {worst(usage):.2f}%")
print(f"  the plan's worst layer       : {plan.get('worstLayer')} (usage {plan.get('worstLayerUsage')})")
PY
