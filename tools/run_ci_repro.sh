#!/usr/bin/env bash
# Run the CI GDS path in the reproduction container.
#
# Mirrors TinyTapeout/tt-gds-action@ttihp27a:
#   ./tt/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l
#   ./tt/tt_tool.py --harden --pdk ihp-sg13cmos5l
# but with --no-docker so the flow runs inside this container (which has
# the PDK and the flow tools), instead of LibreLane's own nested
# --dockerized container.
#
# Usage: run_ci_repro.sh <label>
# Writes /tmp/repro-<label>.log and prints the routing summary.
set -uo pipefail

LABEL="${1:-run}"
REPO=/work
PDK=/pdk

cd "$REPO" || exit 1

# The flow reads the git remote and commit hash for the submission
# metadata. Inside the container the checkout is owned by another uid,
# so git refuses it without this.
git config --global --add safe.directory "$REPO" 2>/dev/null || true

# CI checks tt-support-tools out at tt/ and the action reads the tools
# version from that checkout. Here the same tree is vendored, so point
# tt/ at it.
if [ ! -e "$REPO/tt" ] && [ -d "$REPO/tt-support-tools" ]; then
  ln -sfn tt-support-tools "$REPO/tt"
fi
git config --global --add safe.directory "$REPO/tt" 2>/dev/null || true
git config --global --add safe.directory "$REPO/tt-support-tools" 2>/dev/null || true

echo "=== librelane version ==="
python3 -m librelane --version 2>&1 | head -3

echo "=== step 1: create-user-config (the action does this) ==="
rm -f src/user_config.json src/config_merged.json
python3 tt-support-tools/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l 2>&1 | tail -20
echo "user_config.json:"
cat src/user_config.json 2>/dev/null | head -30

echo
echo "=== config that will be used ==="
python3 - <<'PY'
import json, os
f = "src/config_merged.json"
if not os.path.exists(f):
    print("  (config_merged.json missing)"); raise SystemExit
c = json.load(open(f))
for k in ("SYNTH_STRATEGY","SYNTH_HIERARCHY_MODE","PL_TARGET_DENSITY_PCT",
          "MAX_FANOUT_CONSTRAINT","MAX_TRANSITION_CONSTRAINT","CLOCK_PERIOD",
          "RT_MAX_LAYER","DIE_AREA","VERILOG_FILES"):
    print(f"  {k} = {c.get(k, '<UNSET>')}")
PY

echo
echo "=== step 2: harden (the flow) ==="
START=$(date +%s)
python3 tt-support-tools/tt_tool.py --harden --pdk ihp-sg13cmos5l --no-docker \
  2>&1 | tee "/tmp/repro-$LABEL.log" | tail -120
RC=${PIPESTATUS[0]}
END=$(date +%s)

echo
echo "=== FLOW EXIT: $RC ==="
echo "=== WALL SECONDS: $((END-START)) ==="

LOG="/tmp/repro-$LABEL.log"
echo
echo "=== ROUTING SUMMARY ($LABEL) ==="
echo "-- netlist area / utilisation"
grep -E "Chip area for top module|Effective utilization|IFP-0104" "$LOG" | sed 's/.*Z //' | tail -6
echo "-- global route"
grep -E "GRT-0014|Routed nets|GRT-0018|Total wirelength" "$LOG" | sed 's/.*Z //' | tail -4
echo "-- congestion report"
awk '/Final congestion report/,/Total /' "$LOG" | sed 's/.*Z //' | tail -12
echo "-- DRT violation trace"
grep -E "Number of violations = " "$LOG" | sed 's/.*Z //' | tail -15
echo "-- final DRT"
grep -E "DRT-0199|DRT-0218" "$LOG" | sed 's/.*Z //' | tail -4
echo "-- fanout / slew / timing"
grep -E "RSZ-0034|RSZ-0035|RSZ-0098|RSZ-0046|GRT-0019" "$LOG" | sed 's/.*Z //' | tail -6
echo "-- GDS"
find runs -name "*.gds" -printf "%s %p\n" 2>/dev/null | tail -5
echo "-- any error lines"
grep -iE "\[ERROR|Error:|failed" "$LOG" | sed 's/.*Z //' | tail -12
