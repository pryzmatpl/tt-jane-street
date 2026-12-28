#!/usr/bin/env bash
# Wait for the custom_gds run to finish, and report the host precheck
# container's state alongside it.
# Usage: wait-ci.sh <run_id> <out_file> [max_seconds]
set -uo pipefail

RUN_ID="${1:?run id}"
OUT="${2:?out file}"
MAX="${3:-900}"
DEADLINE=$(( $(date +%s) + MAX ))

TOK=$(grep "^https://" "$HOME/.git-credentials" | grep "github.com" | head -1 | sed -E "s#https://[^:]+:([^@]+)@.*#\1#")
: > "$OUT"

while [ "$(date +%s)" -lt "$DEADLINE" ]; do
  LINE=$(curl -sSL -H "Authorization: Bearer $TOK" -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/pryzmatpl/tt-jane-street/actions/runs/${RUN_ID}/jobs?per_page=100" \
    | python3 -c '
import json,sys
d=json.load(sys.stdin)
out=[]
for j in d.get("jobs",[]):
    step=""
    for s in j.get("steps",[]):
        if s["status"]=="in_progress":
            step=" @ "+s["name"]
            break
    out.append(j["name"]+"="+str(j["status"])+"/"+str(j["conclusion"])+step)
print(" | ".join(out))
')
  PRE=$(docker ps -a --filter name=precheck-25ns --format '{{.Status}}' 2>/dev/null | head -1)
  echo "[$(date -u +%H:%M:%S)] $LINE  || precheck: ${PRE:-gone}" >> "$OUT"
  case "$LINE" in
    *custom_gds=completed*)
      echo "CUSTOM_GDS DONE" >> "$OUT"
      break
      ;;
  esac
  sleep 30
done
