#!/usr/bin/env bash
# What the CI-replica image actually has.
#
# The precheck needs klayout, gdstk, magic-vlsi and yowasp-yosys, and
# the precheck image is built on the CI-replica image because that is
# the one with yowasp-yosys. This reports what is there, so the
# Dockerfile is written from a measurement rather than a guess.
set -uo pipefail

IMAGE="${IMAGE:-tt-ci-repro:full}"

docker run --rm --entrypoint bash "$IMAGE" -lc '
echo "=== the tools ==="
for t in klayout magic yowasp-yosys python3 pip3; do
  printf "%-14s " "$t"
  command -v "$t" || echo ABSENT
done
echo
echo "=== the python packages ==="
python3 - <<'"'"'PYEOF'"'"'
for name in ("gdstk", "klayout", "numpy"):
    try:
        mod = __import__(name)
        print(f"  {name:10s} {getattr(mod, \"__version__\", \"?\")}")
    except Exception as e:
        print(f"  {name:10s} ABSENT ({type(e).__name__})")
PYEOF
echo
echo "=== the versions ==="
klayout -v 2>&1 | head -2
magic --version 2>&1 | head -1
python3 --version 2>&1 | head -1
'
