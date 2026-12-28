#!/usr/bin/env bash
# Poll a GitHub Actions run's jobs and write a compact status line.
# Usage: poll-ci.sh <run_id> <out_file> [iterations] [sleep_seconds]
set -uo pipefail

RUN_ID="${1:?run id}"
OUT="${2:?out file}"
N="${3:-20}"
SLEEP="${4:-30}"

TOK=$(grep "^https://" "$HOME/.git-credentials" | grep "github.com" | head -1 | sed -E "s#https://[^:]+:([^@]+)@.*#\1#")
: > "$OUT"

for i in $(seq 1 "$N"); do
  LINE=$(curl -sSL -H "Authorization: Bearer $TOK" -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/pryzmatpl/tt-jane-street/actions/runs/${RUN_ID}/jobs?per_page=100" \
    | python3 -c '
import json,sys
d=json.load(sys.stdin)
out=[]
for j in d.get("jobs",[]):
    out.append(j["name"]+"="+str(j["status"])+"/"+str(j["conclusion"]))
print(" | ".join(out))
')
  echo "[iter $i] $LINE" >> "$OUT"
  case "$LINE" in
    *custom_gds=completed*precheck=completed*gl_test=completed*)
      echo "ALL THREE COMPLETED" >> "$OUT"
      break
      ;;
  esac
  sleep "$SLEEP"
done
