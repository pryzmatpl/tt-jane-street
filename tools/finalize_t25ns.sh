#!/usr/bin/env bash
# Finalize the 25 ns measurement: pull the measured artefacts back into the
# shared tree and fill the measurement table in docs/flow-rerun-25ns.md.
#
# Idempotent and safe to re-run: it refuses to write a table from a
# metrics file that does not exist.
set -uo pipefail

REPO=/home/node/.jaisiu/workspace/tt-jane-street
OUT="$REPO/runs/t25ns_25ns"
mkdir -p "$OUT"

SSH="ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes
  piotro@172.17.0.1"

R='$HOME/.jaisiu/flow-reruns/t25ns/runs/wokwi'

echo "=== pulling measured artefacts from the host ==="
$SSH "bash -s" <<'EOF' || { echo "PULL_FAILED"; exit 1; }
R=$HOME/.jaisiu/flow-reruns/t25ns/runs/wokwi
if [ ! -f "$R/final/metrics.json" ]; then
  echo "METRICS_NOT_PRESENT_YET"
  exit 1
fi
echo "--- metrics.json ---"; cat "$R/final/metrics.json"
echo "--- resolved.json ---"; cat "$R/resolved.json"
echo "--- sdc ---"
cat "$R/final/sdc/"*.sdc 2>/dev/null || echo "(no sdc)"
echo "--- gds listing ---"
ls -la "$R/final/gds/" 2>/dev/null || echo "(no gds dir)"
EOF

rc=$?
if [ $rc -ne 0 ]; then
  echo "nothing to finalize yet"
  exit 1
fi

# Pull the files individually so the doc filler has real paths.
$SSH "cat \$HOME/.jaisiu/flow-reruns/t25ns/runs/wokwi/final/metrics.json"  > "$OUT/metrics.json"
$SSH "cat \$HOME/.jaisiu/flow-reruns/t25ns/runs/wokwi/resolved.json"    > "$OUT/resolved.json"
$SSH "cat \$HOME/.jaisiu/flow-reruns/t25ns/runs/wokwi/final/sdc/"*.sdc > "$OUT/tt_um_jane_street.sdc" 2>/dev/null || true

echo "=== pulled ==="
ls -la "$OUT"
md5sum "$OUT/metrics.json"

echo "=== filling the measurement table ==="
cd "$REPO" && python3 tools/fill_25ns_table.py \
  "$OUT/metrics.json" "$OUT/resolved.json" "$OUT/tt_um_jane_street.sdc"

echo "=== gate verdict ==="
python3 - "$OUT/metrics.json" <<'PY'
import json,sys
m=json.load(open(sys.argv[1]))
k="timing__setup_vio__count__corner:nom_slow_1p08V_125C"
v=m.get(k)
print(f"{k} = {v}")
print("GATE CLOSED" if v==0 else f"GATE OPEN ({v})")
print(f"hold_vio slow = {m.get('timing__hold_vio__count__corner:nom_slow_1p08V_125C')}")
print(f"route__drc_errors = {m.get('route__drc_errors')}")
print(f"antenna__violating__nets = {m.get('antenna__violating__nets')}")
print(f"design__disconnected_pin__count = {m.get('design__disconnected_pin__count')}")
print(f"design__instance__utilization = {m.get('design__instance__utilization')}")
print(f"design__die__bbox = {m.get('design__die__bbox')}")
PY
echo "=== FINALIZE_DONE ==="
