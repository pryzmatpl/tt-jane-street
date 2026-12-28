#!/usr/bin/env bash
# Probe the host for a simulator and cocotb, in the images and on the host.
set -uo pipefail
echo "=== on the host ==="
for t in iverilog verilator vvp; do
  printf "  %-12s " "$t"
  command -v "$t" || echo "absent"
done
python3 -c "import cocotb; print('  cocotb', cocotb.__version__)" 2>&1 | head -2
echo
echo "=== in tt-ci-repro:full ==="
docker run --rm --entrypoint bash tt-ci-repro:full -lc '
  for t in iverilog verilator vvp yosys yowasp-yosys; do
    printf "  %-14s " "$t"
    command -v "$t" || echo "absent"
  done
  python3 -c "import cocotb; print(\"  cocotb\", cocotb.__version__)" 2>&1 | head -2
  python3 --version
' 2>&1 | head -12
echo
echo "=== in librelane:3.1.0rc1 ==="
docker run --rm --entrypoint bash ghcr.io/librelane/librelane:3.1.0rc1 -lc '
  for t in iverilog verilator vvp; do
    printf "  %-12s " "$t"
    command -v "$t" || echo "absent"
  done
  python3 -c "import cocotb; print(\"  cocotb\", cocotb.__version__)" 2>&1 | head -2
' 2>&1 | head -8
echo
echo "=== pip availability inside the flow image ==="
docker run --rm --entrypoint bash ghcr.io/librelane/librelane:3.1.0rc1 -lc '
  python3 -m pip --version 2>&1 | head -2
  python3 -c "import urllib.request; print(\"net ok\")" 2>&1 | head -2
' 2>&1 | head -5
echo
echo "=== iverilog in the container images already on this machine ==="
docker images --format "{{.Repository}}:{{.Tag}}" | head -20
