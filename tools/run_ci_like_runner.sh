#!/usr/bin/env bash
# Run the GDS flow the way CI does.
#
# CI (.github/workflows/gds.yaml) runs on a plain ubuntu-26.04 runner:
#   1. checkout this repo AND tt-support-tools as ./tt
#   2. pip install -r tt/requirements.txt     <- installs yowasp-yosys
#   3. ./tt/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l
#   4. ./tt/tt_tool.py --harden --pdk ihp-sg13cmos5l
#        -> python -m librelane --docker-no-tty --dockerized \
#              --pdk-root ... --pdk ihp-sg13cmos5l \
#              --run-tag wokwi --force-run-dir runs/wokwi src/config_merged.json
#
# The runner has NO native yosys -- only the pip-installed yowasp-yosys.
# That matters: LibreLane's create_blackbox_model calls yosys with
# stdout=subprocess.PIPE through check_call, which never drains the
# pipe. With the native yosys (present inside the flow image) that
# deadlocks; with yowasp-yosys it completes. This script reproduces the
# runner's toolchain exactly.
set -uo pipefail

LABEL="${1:-run}"
REPO=/work
PDK=/pdk

# LibreLane's --dockerized mode re-enters docker: it mounts the CURRENT
# directory of this process into the flow container. If this process runs
# in a container where the repo is bind-mounted at /work, that nested
# mount refers to the HOST's /work, which is not the repo -- and the
# flow then fails with "Directory 'runs/wokwi' does not exist".
#
# So the repo has to be at its HOST path here. HOST_REPO is the path the
# docker daemon sees; /work is where it is mounted inside this container.
HOST_REPO="${HOST_REPO:-/home/piotro/.jaisiu/workspace/tt-jane-street}"
HOST_PDK="${HOST_PDK:-/home/piotro/.jaisiu/workspace/tt-pdk-ci}"

# Work in the repo. The host path is preferred because LibreLane's
# nested docker mount uses the caller's cwd; when the host path is not
# reachable from here, fall back to the bind-mounted copy.
if [ -d "$HOST_REPO/tt-support-tools" ]; then
  REPO="$HOST_REPO"
else
  REPO=/work
fi

cd "$REPO" || exit 1
# git refuses to operate on a repo owned by another uid (the bind mount
# carries the host's uid, the container runs as root). Register both the
# container path and the host path -- whichever one the flow ends up
# using.
for d in "$REPO" "$HOST_REPO" "$REPO/tt" "$REPO/tt-support-tools" \
         "$HOST_REPO/tt" "$HOST_REPO/tt-support-tools"; do
  [ -d "$d" ] || continue
  git config --global --add safe.directory "$d" 2>/dev/null || true
  gd=$(git -C "$d" rev-parse --absolute-git-dir 2>/dev/null || true)
  [ -n "$gd" ] && git config --global --add safe.directory "$gd" 2>/dev/null || true
done

# CI checks tt-support-tools out at ./tt and the action reads the tools
# version from that checkout. Here the same tree is vendored, so point
# tt/ at it.
if [ ! -e "$REPO/tt" ] && [ -d "$REPO/tt-support-tools" ]; then
  ln -sfn tt-support-tools "$REPO/tt"
fi

echo "=== toolchain (must match the CI runner) ==="
echo "yosys         : $(command -v yosys || echo 'absent (as on CI)')"
echo "yowasp-yosys  : $(command -v yowasp-yosys || echo absent)"
echo "docker        : $(command -v docker || echo absent)"
echo "librelane     : $(python3 -c 'import librelane; print(librelane.__version__)' 2>/dev/null || echo unknown)"

echo
echo "=== step 1: create-user-config ==="
rm -f src/user_config.json src/config_merged.json
python3 tt-support-tools/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l 2>&1 | tail -5

echo
echo "=== the merged config the flow will use ==="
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
# LibreLane refuses --force-run-dir unless the directory already exists.
mkdir -p "$REPO/runs/wokwi"
START=$(date +%s)
# Do NOT pipe the flow's output: LibreLane's own subprocess handling
# writes to pipes, and a reader that does not consume until exit will
# deadlock the flow. Write to a file and read it afterwards.
# tt-support-tools reads the PDK root from PDK_ROOT in the environment
# (project.py:535) and passes it to librelane as --pdk-root. Prefer the
# host path so the nested flow container mounts the same PDK.
if [ -d "$HOST_PDK/ihp-sg13cmos5l" ]; then
  export PDK_ROOT="$HOST_PDK"
else
  export PDK_ROOT="$PDK"
fi
echo "PDK_ROOT = $PDK_ROOT"
python3 tt-support-tools/tt_tool.py --harden --pdk ihp-sg13cmos5l \
  > "/tmp/repro-$LABEL.log" 2>&1
RC=$?
END=$(date +%s)

cp "/tmp/repro-$LABEL.log" "/work/flow-$LABEL.log" 2>/dev/null || true

echo "--- last 30 lines ---"
tail -30 "/tmp/repro-$LABEL.log"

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
grep -E "Number of violations = " "$LOG" | sed 's/.*Z //' | tail -18
echo "-- final DRT"
grep -E "DRT-0199|DRT-0218" "$LOG" | sed 's/.*Z //' | tail -4
echo "-- fanout / slew / timing / clocks"
grep -E "RSZ-0034|RSZ-0035|RSZ-0098|RSZ-0046|GRT-0019" "$LOG" | sed 's/.*Z //' | tail -6
echo "-- GDS"
find runs -name "*.gds" -printf "%s %p\n" 2>/dev/null | tail -5
echo "-- errors"
grep -iE "\[ERROR|Error:|failed" "$LOG" | sed 's/.*Z //' | tail -12
