#!/usr/bin/env bash
# Run the assembler tests on the host.
#
# The gateway has no docker socket and no pytest, so the tests are run
# on the host, where the PDK and the flow artefacts live.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO" || exit 1

if ! python3 -c "import pytest" 2>/dev/null; then
  echo "no pytest on this machine; running the test file directly"
  python3 - <<'PY'
import sys, os
sys.path.insert(0, os.path.join(os.getcwd(), "tools"))
import test_jas  # noqa
PY
  exit 0
fi

python3 -m pytest test/test_jas.py -q -p no:cacheprovider 2>&1 | tail -30
