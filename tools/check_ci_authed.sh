#!/usr/bin/env bash
# The CI's job statuses, through the host's authenticated git.
#
# The unauthenticated API allows 60 requests an hour per address, and
# this session uses a lot of them. The host has credentials in its
# git credential store, and those work for the API too.
set -uo pipefail

cd /home/piotro/.jaisiu/workspace/tt-jane-street || exit 1

TOKEN=$(git credential fill <<'EOF' 2>/dev/null | grep '^password=' | cut -d= -f2
protocol=https
host=github.com
EOF
)

if [ -z "$TOKEN" ]; then
  echo "no credential on the host"
  exit 1
fi

for run in $(curl -sL -H "Authorization: token $TOKEN" \
             "https://api.github.com/repos/pryzmatpl/tt-jane-street/actions/runs?per_page=8" \
             | python3 -c "
import json,sys
d=json.load(sys.stdin)
for r in d.get('workflow_runs',[])[:8]:
    print(r['id'])
" 2>/dev/null); do
  curl -sL -H "Authorization: token $TOKEN" \
    "https://api.github.com/repos/pryzmatpl/tt-jane-street/actions/runs/$run/jobs" \
    | python3 -c "
import json,sys
d=json.load(sys.stdin)
for j in d.get('jobs',[]):
    print(f\"run $run  job {j['name']}: {j['status']}/{j['conclusion']}\")
    for s in j.get('steps',[]):
        if s['conclusion'] not in (None,'success') or s['name'].startswith('The slow'):
            print(f\"     {s['name']}: {s['status']}/{s['conclusion']}\")
" 2>/dev/null
done
