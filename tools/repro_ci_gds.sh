#!/usr/bin/env bash
# Reproduce the CI GDS build locally, exactly as .github/workflows/gds.yaml does.
#
# CI (TinyTapeout/tt-gds-action@ttihp27a) does:
#   pip install -r tt/requirements.txt
#   pip install librelane==3.1.0rc1
#   ./tt/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l
#   ./tt/tt_tool.py --harden --pdk ihp-sg13cmos5l
#
# --harden runs: python -m librelane --docker-no-tty --dockerized \
#                  --pdk ihp-sg13cmos5l --run-tag wokwi --force-run-dir runs/wokwi \
#                  src/config_merged.json
#
# This script runs that same command with --no-docker so the flow runs in
# THIS container (which has the PDK + the flow tools), and prints the
# routing numbers we need: DRT violation count, GRT congested units,
# per-layer usage, netlist area, and wall time.
set -uo pipefail

REPO="${REPO:-/proj}"
cd "$REPO" || exit 1

echo "=== python ==="
python3 -V
python3 -c "import librelane; print('librelane', librelane.__version__ if hasattr(librelane,'__version__') else 'installed')" 2>&1 | tail -2

echo "=== config the flow will use ==="
python3 - <<'PY'
import json
for f in ("src/config.json", "src/config_merged.json"):
    try:
        c = json.load(open(f))
    except Exception as e:
        print(f, "->", e); continue
    keys = ("SYNTH_STRATEGY","SYNTH_HIERARCHY_MODE","PL_TARGET_DENSITY_PCT",
            "MAX_FANOUT_CONSTRAINT","MAX_TRANSITION_CONSTRAINT","CLOCK_PERIOD","RT_MAX_LAYER")
    print(f"-- {f}")
    for k in keys:
        print(f"     {k} = {c.get(k, '<UNSET>')}")
PY

echo "=== running the flow ==="
START=$(date +%s)
python3 -m librelane \
  --no-docker \
  --pdk-root "$PDK_ROOT" \
  --pdk ihp-sg13cmos5l \
  --run-tag wokwi \
  --force-run-dir runs/wokwi \
  src/config_merged.json 2>&1 | tee /tmp/flow.log | tail -400
RC=${PIPESTATUS[0]}
END=$(date +%s)

echo
echo "=== FLOW EXIT: $RC ==="
echo "=== TOTAL WALL SECONDS: $((END-START)) ==="

echo "=== ROUTING SUMMARY ==="
echo "-- netlist area / utilisation"
grep -E "Chip area for top module|IFP-0104|Effective utilization" /tmp/flow.log | sed 's/.*Z //' | tail -5
echo "-- global route congestion"
grep -E "GRT-0014|Routed nets|GRT-0018" /tmp/flow.log | sed 's/.*Z //' | tail -4
awk '/Final congestion report/,/Total /' /tmp/flow.log | sed 's/.*Z //' | tail -12
echo "-- detailed routing violation trace (DRT-0199)"
grep -E "Number of violations = " /tmp/flow.log | sed 's/.*Z //' | tail -12
echo "-- final DRT verdict"
grep -E "DRT-0199|DRT-0218|Number of violations" /tmp/flow.log | sed 's/.*Z //' | tail -5
echo "-- fanout / slew / hold"
grep -E "RSZ-0034|RSZ-0035|RSZ-0098|RSZ-0046" /tmp/flow.log | sed 's/.*Z //' | tail -6
echo "-- GDS produced?"
find runs/wokwi -name "*.gds" -printf "%s %p\n" 2>/dev/null | tail -5
