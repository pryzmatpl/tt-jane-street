#!/usr/bin/env bash
# Re-verify the GPU router on the real GPU.
#
# What this proves, and what it does not:
#
#   PROVES: the ROCm/HIP kernel compiles for gfx1100 (RX 7900 XTX), the
#           planner produces a per-net layer assignment, and the result is
#           self-consistent (every net lands on a legal layer, and the
#           reported per-layer utilisation matches a recount from the
#           assignment).
#
#   DOES NOT PROVE: that the plan is routable. Only OpenROAD can say that.
#           A plan the detailed router rejects means the PLAN is wrong, not
#           that the design is right.
set -uo pipefail

WS=/home/piotro/.jaisiu/workspace
IMG=photonip-gpu-router:rocm

echo "=== the image ==="
docker images --format '{{.Repository}}:{{.Tag}}' | grep -E "gpu-router" || {
  echo "  no gpu-router image -- build it first"
  exit 1
}

echo
echo "=== the GPU (needs /dev/kfd and /dev/dri exposed) ==="
docker run --rm --device=/dev/kfd --device=/dev/dri \
  --security-opt seccomp=unconfined \
  --entrypoint rocm-smi "$IMG" --showproductname 2>&1 | head -8

echo
echo "=== the self-test ==="
docker run --rm --device=/dev/kfd --device=/dev/dri \
  --security-opt seccomp=unconfined \
  --entrypoint /router/build/gpu-router "$IMG" selftest 2>&1 | tail -25
echo "selftest exit: ${PIPESTATUS[0]}"
