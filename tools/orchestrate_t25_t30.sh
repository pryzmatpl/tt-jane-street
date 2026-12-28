#!/usr/bin/env bash
# Orchestrate the whole measurement chain, unattended:
#
#   1. wait for the 25 ns run to produce final/metrics.json
#   2. pull the measured artefacts into the shared tree
#   3. fill the 25 ns measurement table in docs/flow-rerun-25ns.md
#      (verbatim, from the flow's own output -- never a projection)
#   4. if the measured 25 ns setup violation count is above 0, LAUNCH the
#      30 ns contingency run and wait for it, then fill the 30 ns table
#      in docs/flow-rerun-30ns.md
#
# It is idempotent and refuses to write a table from a metrics file that
# does not exist, so the docs can never claim a value that was not
# measured.
set -uo pipefail

REPO=/home/node/.jaisiu/workspace/tt-jane-street
OUT25="$REPO/runs/t25ns_25ns"
OUT30="$REPO/runs/t30ns_30ns"

# The run START timestamps, in UTC. The metrics file's mtime is the
# run's COMPLETION time, and the flow writes no start time of its own,
# so the start is recorded here from the launcher.
RUN_START_25="2026-12-28 09:55 UTC"
RUN_START_30=""

SSH="ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes
  piotro@172.17.0.1"

say() { echo "[$(date -u +%FT%TZ)] $*"; }

pull_one() {   # $1 = host run dir under flow-reruns, $2 = out dir
  local host_run="$1" out="$2"
  mkdir -p "$out"
  $SSH "cat \$HOME/.jaisiu/flow-reruns/${host_run}/runs/wokwi/final/metrics.json" > "$out/metrics.json" || return 1
  $SSH "cat \$HOME/.jaisiu/flow-reruns/${host_run}/resolved.json"    > "$out/resolved.json" || return 1
  $SSH "cat \$HOME/.jaisiu/flow-reruns/${host_run}/runs/wokwi/final/sdc/"*.sdc > "$out/tt_um_jane_street.sdc" 2>/dev/null || true
  # A truncated metrics.json is worse than none -- refuse it.
  python3 - "$out/metrics.json" <<'PY' || return 1
import json, sys
try:
    json.load(open(sys.argv[1]))
except Exception as e:
    print("REFUSING: metrics.json is not valid JSON:", e); sys.exit(1)
PY
  return 0
}

verdict_of() {   # $1 = metrics.json -> prints the setup count
  python3 - "$1" <<'PY'
import json,sys
m=json.load(open(sys.argv[1]))
print(m.get("timing__setup_vio__count__corner:nom_slow_1p08V_125C"))
PY
}

say "=== STEP 1: wait for the 25 ns metrics ==="
bash "$REPO/tools/await_t25ns_metrics.sh" || { say "25 ns metrics never arrived"; exit 1; }
say "25 ns metrics arrived"

say "=== STEP 2: pull the 25 ns artefacts ==="
pull_one t25ns "$OUT25" || { say "PULL_25_FAILED"; exit 1; }
ls -la "$OUT25"

say "=== STEP 3: fill the 25 ns table ==="
cd "$REPO" && python3 tools/fill_25ns_table.py \
  "$OUT25/metrics.json" "$OUT25/resolved.json" "$OUT25/tt_um_jane_street.sdc" \
  "$RUN_START_25"

COUNT25=$(verdict_of "$OUT25/metrics.json")
say "25 ns measured setup_vio (slow corner) = $COUNT25"

if [ "$COUNT25" = "0" ]; then
  say "=== STEP 4: gate CLOSED at 25 ns -- the 30 ns contingency is NOT required ==="
  say "ORCHESTRATE_DONE (25ns_closed, 30ns_not_run)"
  exit 0
fi

say "=== STEP 4: setup_vio = $COUNT25 (> 0) -- the 30 ns contingency IS required ==="

say "=== STEP 5: launch the 30 ns run on the host ==="
RUN_START_30="$(date -u +"%Y-%m-%d %H:%M UTC")"
$SSH "bash -lc 'cd \$HOME/.jaisiu/flow-reruns && nohup bash \$HOME/.jaisiu/flow-reruns/launch-t30ns.sh > \$HOME/.jaisiu/flow-reruns/t30ns-run.log 2>&1 & echo LAUNCHED pid=\$!'" \
  || { say "LAUNCH_30_FAILED"; exit 1; }
sleep 30
$SSH "ls \$HOME/.jaisiu/flow-reruns/t30ns/runs/wokwi 2>/dev/null | grep -E '^[0-9]' | sort | tail -3" || true

say "=== STEP 6: wait for the 30 ns metrics ==="
bash "$REPO/tools/await_t30ns_metrics.sh" || { say "30 ns metrics never arrived"; exit 1; }

say "=== STEP 7: pull the 30 ns artefacts ==="
pull_one t30ns "$OUT30" || { say "PULL_30_FAILED"; exit 1; }
ls -la "$OUT30"

say "=== STEP 8: fill the 30 ns table ==="
cd "$REPO" && python3 tools/fill_t30ns_table.py \
  "$OUT30/metrics.json" "$OUT30/resolved.json" "$OUT30/tt_um_jane_street.sdc" \
  "$RUN_START_30"

COUNT30=$(verdict_of "$OUT30/metrics.json")
say "30 ns measured setup_vio (slow corner) = $COUNT30"
say "ORCHESTRATE_DONE (25ns=$COUNT25, 30ns=$COUNT30)"
