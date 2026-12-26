#!/usr/bin/env bash
# The CI's status, without the GitHub API's rate limit.
#
# The API allows 60 requests an hour per address, and this session
# uses a lot of them. The git protocol is not rate limited, so the
# commit that HEAD points at is read from there -- which is enough to
# know whether the pushes landed.
#
# The RUNNING JOBS still need the API, so this reports what it can
# without it, and says so.
set -uo pipefail

REPO="${REPO:-https://github.com/pryzmatpl/tt-jane-street.git}"

echo "=== the remote's HEAD ==="
git ls-remote "$REPO" HEAD 2>&1 | head -2

echo
echo "=== the local branch ==="
cd "$(dirname "$0")/.." || exit 1
git log --oneline -1
git status --short | head -5
echo "  (nothing above means the working tree is clean)"

echo
echo "=== the API's rate limit ==="
curl -sL "https://api.github.com/rate_limit" 2>/dev/null | python3 -c "
import json, sys
try:
    d = json.load(sys.stdin)
    core = d.get('resources', {}).get('core', {})
    print(f\"  {core.get('remaining')} of {core.get('limit')} left\")
    if core.get('remaining', 0) == 0:
        print('  the API is exhausted; the job statuses are not available')
except Exception:
    print('  (the rate limit could not be read)')
"
