#!/usr/bin/env bash
# Commit the readiness record and the README status block, and push.
set -uo pipefail
cd "$HOME/.jaisiu/workspace/tt-jane-street" || exit 1

git add \
  docs/submission-readiness-2027-01-18.md \
  README.md \
  tools/await-precheck.sh \
  tools/fetch-precheck-verdict.sh \
  tools/push-clock-consistency.sh

git -c user.name="Jaisiu" -c user.email="agents@pryzm.at" commit -m "docs: the readiness record, rewritten against the measured 25 ns state

The record now says what is measured and what is not, with the numbers.

Measured and closed:
  * setup violations at the slow corner: 0 (was 151 at 17 ns)
  * hold violations: 0
  * worst setup slack: +0.6722 ns; fmax 41.1052 MHz against 40 MHz
  * route DRC 0, power grid 0, antenna 0, lint 0, critical disconnects 0
  * the shipped GDS is the 25 ns one (b5d5a78d...), not the 17 ns
    baseline that was in submission/ before
  * KLayout DRC over the 25 ns GDS: 0 errors, 33 checks

Still not_run, and named as such:
  * the precheck on the shipped artefact -- running on the host since
    15:09 UTC, verdict pending
  * the gl_test and viewer CI jobs
  * the FPGA bitstream (optional per the FAQ, not a submission item)

The README's status block now leads with the current measured state
rather than the historical release, and states the clock as a single
source of truth.

Co-Authored-By: Jaisiu <agents@pryzm.at>" || echo "(nothing to commit)"

git push origin master:main
echo
echo "=== remote head ==="
git ls-remote origin HEAD
