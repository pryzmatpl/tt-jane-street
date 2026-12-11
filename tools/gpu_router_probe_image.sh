#!/usr/bin/env bash
# What is actually inside the GPU-router image, and how must it be run?
set -uo pipefail
IMG=photonip-gpu-router:rocm

echo "=== entrypoint / cmd / workdir ==="
docker inspect "$IMG" --format 'Entrypoint={{.Config.Entrypoint}} Cmd={{.Config.Cmd}} Workdir={{.Config.WorkingDir}}'

echo
echo "=== the built binary ==="
docker run --rm --entrypoint sh "$IMG" -c 'ls -la /app 2>/dev/null; echo "--- search ---"; find / -maxdepth 4 -name "gpu_router*" 2>/dev/null | head -10' 2>&1 | head -20

echo
echo "=== the GPU device nodes on the host ==="
ls -la /dev/kfd /dev/dri 2>&1 | head -8

echo
echo "=== a run WITH the GPU exposed ==="
docker run --rm --device=/dev/kfd --device=/dev/dri --security-opt seccomp=unconfined \
  --entrypoint sh "$IMG" -c 'rocm-smi --showproductname 2>&1 | head -8' 2>&1 | head -12
