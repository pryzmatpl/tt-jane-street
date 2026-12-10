#!/usr/bin/env bash
# Run the flow in the CI container image itself.
#
# CI runs, inside ghcr.io/librelane/librelane:3.1.0rc1:
#   python -m librelane --pdk-root <root> --pdk ihp-sg13cmos5l \
#       --run-tag wokwi --force-run-dir runs/wokwi src/config_merged.json
#
# That image is the one CI pulls (digest sha256:95c84e53d1859d0c2a1a766038679845b0cfd215d317785880c909d949818e07,
# seen in the CI log). Running it directly gives the same tools without
# needing a nested container engine.
#
# The PDK root must contain ihp-sg13cmos5l with libs.tech/openlane ->
# librelane symlinked (the TOOLCHAIN doc records that symlink).
set -uo pipefail

LABEL="${1:-run}"
REPO=/work
PDK=/pdk

cd "$REPO" || exit 1

echo "=== build the merged config the action would build ==="
python3 - <<'PY' 2>&1 | tail -30
import json, os, sys
sys.path.insert(0, "/work/tt-support-tools")
import types
if "klayout" not in sys.modules:
    kl = types.ModuleType("klayout"); kl.db = types.ModuleType("klayout.db")
    sys.modules["klayout"] = kl; sys.modules["klayout.db"] = kl.db
from librelane_utils import librelane_user_config
from config_utils import override_config, read_config, write_config

ours = {k: v for k, v in json.load(open("src/config.json")).items()
        if not k.startswith("//")}
uc = librelane_user_config(
    "ihp-sg13cmos5l", "8x4", "tt_um_jane_street",
    ["dir::project.sv", "dir::pio.sv"],
    "dir::../tt/tech/ihp-sg13cmos5l",
)
json.dump(uc, open("src/user_config.json", "w"), indent=2)
merged = override_config(dict(ours), uc)
write_config(merged, "src/config_merged.json")
for k in ("SYNTH_STRATEGY","SYNTH_HIERARCHY_MODE","PL_TARGET_DENSITY_PCT",
          "MAX_FANOUT_CONSTRAINT","MAX_TRANSITION_CONSTRAINT","CLOCK_PERIOD",
          "RT_MAX_LAYER","DIE_AREA"):
    print(f"  {k} = {merged.get(k, '<UNSET>')}")
PY

echo
echo "=== run the flow ==="
START=$(date +%s)
# NOTE: do NOT pipe the flow through `tail` here. The flow's yosys step
# writes to a pipe; if the reader does not consume it until the process
# exits, yosys blocks on pipe_write and the flow deadlocks. Redirect to
# a file inside the container instead and read the file afterwards.
python3 -m librelane \
  --pdk-root "$PDK" \
  --pdk ihp-sg13cmos5l \
  --run-tag wokwi \
  --force-run-dir runs/wokwi \
  src/config_merged.json > /tmp/repro-$LABEL.log 2>&1
RC=$?
END=$(date +%s)

# Copy the log out of the container's /tmp into the repo so the host can
# read it (the container /tmp is not the host /tmp).
cp "/tmp/repro-$LABEL.log" "/work/flow-$LABEL.log" 2>/dev/null || true

echo "--- last 40 lines of the flow log ---"
tail -40 "/tmp/repro-$LABEL.log"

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
