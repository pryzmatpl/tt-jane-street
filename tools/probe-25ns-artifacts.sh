#!/usr/bin/env bash
# Locate the 25 ns run's artefacts on the host and report their digests.
set -uo pipefail
SSH="ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  -o ConnectTimeout=10 piotro@172.17.0.1"

$SSH 'bash -s' <<'REMOTE'
echo "=== the isolated copy ==="
ls -d ~/.jaisiu/flow-reruns/*/ 2>&1
echo
echo "=== the 25 ns run tree ==="
R=~/.jaisiu/flow-reruns/t25ns/runs/wokwi/final
ls -la --time-style=+%H:%M "$R/gds/" "$R/lef/" 2>&1 | head -14
echo
echo "=== digests of the 25 ns artefacts ==="
sha256sum "$R/gds/"*.gds "$R/lef/"*.lef "$R/pnl/"*.v 2>&1 | head -6
echo
echo "=== the 25 ns metrics (setup gate) ==="
python3 - <<'PY'
import json
m = json.load(open("/home/piotro/.jaisiu/flow-reruns/t25ns/runs/wokwi/final/metrics.json"))
for k in ("timing__setup_vio__count__corner:nom_slow_1p08V_125C",
          "timing__hold_vio__count",
          "route__drc_errors",
          "design__disconnected_pin__count"):
    print(" ", k, "=", m.get(k))
PY
REMOTE
