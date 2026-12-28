#!/usr/bin/env bash
# Fetch a job's log from a run and print the tail.
# Usage: job-log.sh <run_id> <job_name> [tail_lines]
set -uo pipefail

RUN_ID="${1:?run id}"
JOB_NAME="${2:?job name}"
TAIL="${3:-40}"

TOK=$(grep "^https://" "$HOME/.git-credentials" | grep "github.com" | head -1 | sed -E "s#https://[^:]+:([^@]+)@.*#\1#")
H=(-H "Authorization: Bearer $TOK" -H "Accept: application/vnd.github+json")

JID=$(curl -sSL "${H[@]}" \
  "https://api.github.com/repos/pryzmatpl/tt-jane-street/actions/runs/${RUN_ID}/jobs?per_page=100" \
  | python3 -c '
import json,sys
d=json.load(sys.stdin)
ids=[j["id"] for j in d.get("jobs",[]) if j["name"]=="'"$JOB_NAME"'"]
print(ids[0] if ids else "")
')
if [ -z "$JID" ]; then echo "NO JOB NAMED $JOB_NAME"; exit 1; fi
echo "JOB $JOB_NAME = $JID"

curl -sSL "${H[@]}" -o /tmp/joblog.txt \
  "https://api.github.com/repos/pryzmatpl/tt-jane-street/actions/jobs/${JID}/logs"

echo "--- the last $TAIL lines ---"
tail -n "$TAIL" /tmp/joblog.txt
