#!/usr/bin/env bash
# The timing metrics from a flow step.
#
# OpenROAD writes its metrics as JSON, and the keys are the ones that
# matter for the competition's timing question: the setup violations at
# the slow corner, the slack, and the fanout and slew counts.
#
# Usage:
#   tools/read_metrics.sh [run-dir] [step-number]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(dirname "$HERE")"
WS="$(dirname "$REPO")"

RUN="${1:-$WS/tt-jane-street/runs/wokwi}"
STEP="${2:-}"

if [ -n "$STEP" ]; then
  RUN="$RUN/$STEP"
fi

echo "=== the metrics in $RUN ==="
python3 - "$RUN" <<'PYEOF'
import json, os, sys, glob

run = sys.argv[1]
files = glob.glob(os.path.join(run, "*metrics*.json"))
if not files:
    print("  no metrics file")
    raise SystemExit(0)

with open(files[0]) as fh:
    d = json.load(fh)

WANT = ("setup__", "violation", "slack", "fanout", "slew", "hold__", "tns", "wns", "fmax")

for k in sorted(d):
    if any(w in k.lower() for w in WANT):
        v = d[k]
        if isinstance(v, (int, float)):
            print(f"  {k} = {v}")
        else:
            print(f"  {k} = {v}")
PYEOF
