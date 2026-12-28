#!/usr/bin/env bash
# Wait for the orchestrator to finish, then commit the MEASURED documents.
#
# It refuses to commit a document whose gated values are still not_run:
# the table filler only writes measured values, and this script checks
# that the flow's own metrics file really produced them.
set -uo pipefail

REPO=/home/node/.jaisiu/workspace/tt-jane-street
M25="$REPO/runs/t25ns_25ns/metrics.json"
M30="$REPO/runs/t30ns_30ns/metrics.json"

say() { echo "[$(date -u +%FT%TZ)] $*"; }

say "=== waiting for the orchestrator to finish ==="
# The orchestrator (job b1b10edd) pulls the metrics into runs/ and fills
# the tables. It is done when the 25 ns metrics exist AND (the gate is
# closed OR the 30 ns metrics exist).
while true; do
  if [ -f "$M25" ]; then
    COUNT=$(python3 -c "import json;print(json.load(open('$M25')).get('timing__setup_vio__count__corner:nom_slow_1p08V_125C'))")
    if [ "$COUNT" = "0" ] || [ -f "$M30" ]; then
      say "orchestrator done (25ns count=$COUNT)"
      break
    fi
  fi
  sleep 120
done

say "=== committing the measured documents in the chip repository ==="
cd "$REPO" || exit 1

# Guard: the table must hold the MEASURED count, not the not_run
# placeholder. The orchestrator pulls the metrics and fills the table in
# two steps, so the metrics file can exist a moment before the table is
# filled -- committing in that window would commit a not_run table.
table_has_measurement() {   # $1 = doc, $2 = metrics
  python3 - "$1" "$2" <<'PY2'
import json, re, sys
doc = open(sys.argv[1]).read()
try:
    m = json.load(open(sys.argv[2]))
except Exception:
    sys.exit(1)
blk = doc.split("<!-- MEASUREMENT-TABLE")[1] if "<!-- MEASUREMENT-TABLE" in doc else ""
if "not_run" in blk:
    sys.exit(1)
want = m.get("timing__setup_vio__count__corner:nom_slow_1p08V_125C")
if want is None:
    sys.exit(1)
if f"**{want}**" not in blk:
    sys.exit(1)
sys.exit(0)
PY2
}

while ! table_has_measurement docs/flow-rerun-25ns.md "$M25"; do
  say "25 ns table still not_run -- waiting for the filler"
  sleep 60
done

git add docs/flow-rerun-25ns.md
git commit -m "docs(timing): the 25 ns measurement -- the setup gate, measured, not projected

The host flow re-run at CLOCK_PERIOD 25 ns finished and its own
final/metrics.json is the source of every number in the table. The
gate is reported as closed only if the measured
timing__setup_vio__count__corner:nom_slow_1p08V_125C is exactly 0;
otherwise the exact nonzero count is printed.

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>" || true

if [ -f "$M30" ]; then
  git add docs/flow-rerun-30ns.md
  git commit -m "docs(timing): the 30 ns contingency measurement -- the gate, measured

The contingency run was launched only because the measured 25 ns setup
violation count was above 0. Its numbers come from its own
final/metrics.json.

Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>" || true
fi

say "=== chip repo log ==="
git log --oneline -4
git show --stat --oneline HEAD
say "=== FINALIZE_DONE ==="
