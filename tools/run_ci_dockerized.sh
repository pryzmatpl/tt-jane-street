#!/usr/bin/env bash
# Run the CI GDS path with LibreLane's own container -- the exact thing
# CI does.
#
# CI: ./tt/tt_tool.py --harden --pdk ihp-sg13cmos5l
#   -> python -m librelane --docker-no-tty --dockerized --pdk ihp-sg13cmos5l
#         --run-tag wokwi --force-run-dir runs/wokwi src/config_merged.json
#
# --dockerized makes LibreLane run the flow inside
# ghcr.io/librelane/librelane:3.1.0rc1, which is the image CI uses.
# We reproduce that here, with the PDK mounted in.
set -uo pipefail

LABEL="${1:-run}"
REPO=/work

cd "$REPO" || exit 1
git config --global --add safe.directory "$REPO" 2>/dev/null || true
if [ ! -e "$REPO/tt" ] && [ -d "$REPO/tt-support-tools" ]; then
  ln -sfn tt-support-tools "$REPO/tt"
fi
# The tools checkout has its own .git; git resolves the ownership check
# against the real git dir, not the symlink path.
for d in "$REPO/tt" "$REPO/tt-support-tools"; do
  [ -d "$d" ] || continue
  git config --global --add safe.directory "$d" 2>/dev/null || true
  gd=$(git -C "$d" rev-parse --absolute-git-dir 2>/dev/null || true)
  [ -n "$gd" ] && git config --global --add safe.directory "$gd" 2>/dev/null || true
done

echo "=== step 1: create-user-config ==="
rm -f src/user_config.json src/config_merged.json
python3 tt-support-tools/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l 2>&1 | tail -10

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
          "RT_MAX_LAYER","DIE_AREA"):
    print(f"  {k} = {c.get(k, '<UNSET>')}")
PY

echo
echo "=== step 2: harden (dockerized, as CI) ==="
START=$(date +%s)
python3 tt-support-tools/tt_tool.py --harden --pdk ihp-sg13cmos5l \
  2>&1 | tee "/tmp/repro-$LABEL.log" | tail -150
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
grep -E "GRT-0014|Routed nets|GRT-0018" "$LOG" | sed 's/.*Z //' | tail -4
echo "-- congestion report"
awk '/Final congestion report/,/Total /' "$LOG" | sed 's/.*Z //' | tail -12
echo "-- DRT violation trace"
grep -E "Number of violations = " "$LOG" | sed 's/.*Z //' | tail -15
echo "-- final DRT"
grep -E "DRT-0199|DRT-0218" "$LOG" | sed 's/.*Z //' | tail -4
echo "-- fanout / slew / timing / clocks"
grep -E "RSZ-0034|RSZ-0035|RSZ-0098|RSZ-0046|GRT-0019" "$LOG" | sed 's/.*Z //' | tail -6
echo "-- GDS"
find runs -name "*.gds" -printf "%s %p\n" 2>/dev/null | tail -5
echo "-- errors"
grep -iE "\[ERROR|Error:|failed" "$LOG" | sed 's/.*Z //' | tail -12
