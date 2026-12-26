#!/usr/bin/env bash
# Stop the stale local flow run.
#
# WHY
#
# The local run that was going on the host started at 12:47 with the
# OLD config -- PDN_VWIDTH 1, margins 3/4/3 -- because it was
# launched before the fixes landed. It cannot answer the question it
# was launched to answer, and it is holding the machine.
#
# The CI's gds job is the authoritative run: it uses the committed
# config, on the same action, with the same pinning.
set -uo pipefail

echo "=== what is running ==="
ps aux | grep -E "[o]penroad|[r]un_flow_on_host" | awk '{print $2, $10, $11, $12}' | head -10

echo
echo "=== stopping it ==="
pkill -f "run_flow_on_host" 2>/dev/null || true
pkill -f "openroad" 2>/dev/null || true
sleep 3

echo
echo "=== what is left ==="
ps aux | grep -E "[o]penroad|[r]un_flow_on_host" | awk '{print $2, $10, $11, $12}' | head -10
echo "(nothing above means it stopped)"
