#!/usr/bin/env bash
# Block until the isolated 30 ns measurement run finishes, then print the
# measured metrics the acceptance criteria ask for.
#
# Prints, verbatim from runs/wokwi/final/metrics.json:
#   setup_vio count, hold_vio count, route DRC, antenna, disconnected pins,
#   utilisation, die bbox -- plus the clock period and run timestamps.
set -uo pipefail

ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  piotro@172.17.0.1 'bash -s' <<'EOF' || echo "SSH_FAILED"
D=$HOME/.jaisiu/flow-reruns
R="$D/t30ns/runs/wokwi"
M="$R/final/metrics.json"

DEADLINE=$(( $(date +%s) + 25200 ))   # 7 h hard cap

while [ ! -f "$M" ]; do
  now=$(date -u +%FT%TZ)
  step=$(ls "$R" 2>/dev/null | grep -E '^[0-9]' | sort | tail -1)
  alive=$(pgrep -fc 'run_ci_like_runner' 2>/dev/null || echo 0)
  echo "[$now] step=${step:-none} alive=${alive:-0} waiting for final/metrics.json"
  if [ "$(date +%s)" -gt "$DEADLINE" ]; then
    echo "TIMEOUT_WAITING_FOR_METRICS"
    tail -40 "$D/t30ns-run.log" 2>/dev/null
    exit 1
  fi
  sleep 240
done

echo "=== METRICS FOUND ==="
date -u +%FT%TZ
python3 - "$M" "$R/resolved.json" <<'PY'
import json, os, sys
m = json.load(open(sys.argv[1]))
res = {}
if os.path.exists(sys.argv[2]):
    try: res = json.load(open(sys.argv[2]))
    except Exception: res = {}

def g(k):
    return m.get(k, "<ABSENT>")

print("--- CLOCK / RUN IDENTITY ---")
print("CLOCK_PERIOD (resolved.json) =", res.get("CLOCK_PERIOD", "<ABSENT>"))
print("metrics.json path  =", sys.argv[1])
print("metrics.json mtime =", os.path.getmtime(sys.argv[1]))

print("--- GATE: SETUP VIOLATIONS ---")
for k in sorted(m):
    if k.startswith("timing__setup_vio__count"):
        print(f"{k} = {m[k]}")
print("--- GATE: HOLD VIOLATIONS ---")
for k in sorted(m):
    if k.startswith("timing__hold_vio__count"):
        print(f"{k} = {m[k]}")
print("--- SLOW CORNER SLACK / TNS / FMAX ---")
for k in sorted(m):
    if ("nom_slow_1p08V_125C" in k) and any(t in k for t in
        ("timing__setup__ws","timing__setup__tns","timing__setup__wns",
         "timing__clock__fmax")):
        print(f"{k} = {m[k]}")
print("--- ROUTE DRC ---")
for k in sorted(m):
    if k.startswith("route__drc_errors") and "__iter" not in k:
        print(f"{k} = {m[k]}")
print("--- ANTENNA ---")
for k in sorted(m):
    if "antenna" in k.lower():
        print(f"{k} = {m[k]}")
print("--- DISCONNECTED PINS ---")
for k in sorted(m):
    if "disconnected" in k.lower():
        print(f"{k} = {m[k]}")
print("--- UTILISATION / AREA / DIE BBOX ---")
for k in ("design__instance__count","design__instance__area","design__die__area",
          "design__die__bbox","design__instance__utilization"):
    print(f"{k} = {g(k)}")
print("--- POWER / IR ---")
for k in ("design__power_grid_violation__count","ir__drop__worst"):
    print(f"{k} = {g(k)}")
PY
echo "=== SDC create_clock ==="
grep -h "create_clock" "$R/final/sdc/"*.sdc 2>/dev/null || echo "(no sdc found)"
echo "=== FLOW EXIT LINE ==="
grep -E "FLOW EXIT|WALL SECONDS" "$D/t30ns-run.log" 2>/dev/null | tail -4
echo "=== DONE ==="
EOF
