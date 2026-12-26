#!/usr/bin/env bash
# Can the precheck's tools be pip-installed into the CI-replica image?
#
# The precheck needs:
#
#   klayout       >= 0.30.8  (the gf180mcu rule deck uses
#                             LayoutToNetlist#copy, which older
#                             KLayout lacks)
#   gdstk         0.9.52
#   magic-vlsi    (the "Magic LEF read" check)
#   yowasp-yosys  (the Verilog syntax check)
#
# The CI-replica image has yowasp-yosys and a working pip, but no
# klayout and no magic. This tests whether pip can supply klayout and
# gdstk, and reports what magic would still need.
set -uo pipefail

IMAGE="${IMAGE:-tt-ci-repro:full}"

docker run --rm --entrypoint bash "$IMAGE" -lc '
set -uo pipefail

echo "=== installing klayout and gdstk ==="
pip install --quiet --no-cache-dir "klayout>=0.30.8,<0.31.0" "gdstk==0.9.52" 2>&1 | tail -3

echo
echo "=== what did we get? ==="
python3 - <<'"'"'PYEOF'"'"'
import importlib
for name in ("klayout", "gdstk", "numpy"):
    try:
        mod = importlib.import_module(name)
        version = getattr(mod, "__version__", "?")
        print("  %-10s %s" % (name, version))
    except Exception as e:
        print("  %-10s ABSENT (%s)" % (name, type(e).__name__))
PYEOF

echo
echo "=== the klayout binary ==="
python3 -c "import klayout, os; print(os.path.dirname(klayout.__file__))" 2>&1 | tail -1
find / -name "klayout" -type f -perm -u+x 2>/dev/null | head -3

echo
echo "=== magic ==="
command -v magic || echo "  magic ABSENT -- the Magic LEF read check needs it"
'
