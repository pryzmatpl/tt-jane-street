#!/usr/bin/env bash
# Watch a CI gds job's log for the flow step it is on.
#
# The job's own log is the only way to see how far the flow has got
# without waiting for the job to finish, and the job takes hours.
#
# Usage: watch_ci_gds.sh <run id>
set -uo pipefail

RUN="${1:?usage: watch_ci_gds.sh <run id>}"
REPO=/home/piotro/.jaisiu/workspace/tt-jane-street

TOKEN=$(cd "$REPO" && git credential fill <<'EOF' 2>/dev/null | grep '^password=' | cut -d= -f2
protocol=https
host=github.com
EOF
)
[ -z "$TOKEN" ] && { echo "no credential"; exit 1; }

JOB=$(curl -sL -H "Authorization: token $TOKEN" \
  "https://api.github.com/repos/pryzmatpl/tt-jane-street/actions/runs/$RUN/jobs" \
  | python3 -c "import json,sys;print(json.load(sys.stdin)['jobs'][0]['id'])")

echo "run $RUN job $JOB"
curl -sL -H "Authorization: token $TOKEN" \
  "https://api.github.com/repos/pryzmatpl/tt-jane-street/actions/jobs/$JOB/logs" \
  | grep -oE "\[[0-9]{2}:[0-9]{2}:[0-9]{2}\].*(step|Step|openroad|klayout|magic|SUMMARY|ERROR|violation|Setup|setup)" \
  | tail -25
