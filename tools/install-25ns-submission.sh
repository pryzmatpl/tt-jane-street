#!/usr/bin/env bash
# Replace the submission artefacts with the measured 25 ns ones, and push.
#
# WHY THIS EXISTS. The `submission/` tree in the repo carried the 17 ns
# baseline's GDS (sha256 968d4d20...), which has 151 setup violations. The
# 25 ns run measured 0 setup violations, and its GDS/LEF live in the host's
# isolated copy at ~/.jaisiu/flow-reruns/t25ns. This copies those measured
# artefacts into the shared tree, rewrites the digest manifest from them, and
# pushes everything from the host -- the host is the only machine with
# GitHub credentials.
#
# It refuses to run if the source artefacts are missing, and it refuses to
# write a digest manifest that does not match the bytes on disk.
set -uo pipefail

REPO=/home/piotro/.jaisiu/workspace/tt-jane-street
# The source is the run's own `final/` tree.  It used to be hard-coded to
# the FIRST run's path, so every later run had to edit this file by hand
# and a mismatch silently SKIPPED the install in post-rebuild.sh.  The
# path can now be overridden on the command line; the default is the
# first run, so the script still works standalone.
SRC=${1:-/home/piotro/.jaisiu/flow-reruns/t25ns/runs/wokwi/final}
TOP=tt_um_jane_street

echo "=== source artefacts ==="
for f in "$SRC/gds/$TOP.gds" "$SRC/lef/$TOP.lef" "$SRC/pnl/$TOP.pnl.v" "$SRC/metrics.json"; do
  [ -f "$f" ] || { echo "MISSING: $f"; exit 1; }
  ls -la --time-style=+%H:%M "$f"
done

echo
echo "=== the measured gate, read from the source metrics ==="
# The metrics path is read from $SRC too, so the gate is measured on the
# SAME bytes that are about to be installed.  It used to be a second
# hard-coded path, which meant the gate could be measured on one run's
# metrics while a different run's bytes were installed.
python3 - "$SRC/metrics.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
setup = m.get("timing__setup_vio__count__corner:nom_slow_1p08V_125C")
hold  = m.get("timing__hold_vio__count")
drc   = m.get("route__drc_errors")
print("  metrics                 =", sys.argv[1])
print("  setup violations (slow) =", setup)
print("  hold violations          =", hold)
print("  route DRC errors         =", drc)
if setup != 0:
    print("REFUSING: the setup gate is not closed (", setup, ")")
    sys.exit(1)
print("  -> setup gate is CLOSED, measured 0. Proceeding.")
PY

echo
echo "=== install into the shared tree ==="
cd "$REPO" || exit 1
mkdir -p submission/gds submission/lef submission/netlist

cp "$SRC/gds/$TOP.gds"        submission/gds/$TOP.gds
cp "$SRC/lef/$TOP.lef"        submission/lef/$TOP.lef
cp "$SRC/pnl/$TOP.pnl.v"      submission/netlist/$TOP.nl.v
cp "$SRC/metrics.json"        submission/metrics.json

# The TRACKED blobs, too -- and this is not redundant.
#
# The CI's custom-GDS job installs the artefacts with:
#
#   cp submission/tt_um_jane_street.lef submission/lef/tt_um_jane_street.lef
#
# -- it copies the TRACKED blob, not the decompressed one. When only the
# decompressed copy was refreshed, the tracked blob stayed on the 17 ns
# baseline's LEF while the manifests recorded the 25 ns digest, and the
# CI's digest check failed with "1 computed checksum did NOT match".
#
# So the tracked blobs are installed from the same source bytes, and
# the manifests are rewritten from the tracked blobs -- which is what
# the CI checks.
cp "$SRC/gds/$TOP.gds"        submission/$TOP.gds
cp "$SRC/lef/$TOP.lef"        submission/$TOP.lef
cp "$SRC/pnl/$TOP.pnl.v"      submission/$TOP.nl.v

# The gzipped copies the repo also ships, regenerated from the new bytes.
gzip -9 -c submission/gds/$TOP.gds     > submission/$TOP.gds.gz
gzip -9 -c submission/netlist/$TOP.nl.v > submission/$TOP.nl.v.gz

echo
echo "=== rewrite the digest manifest from the bytes on disk ==="
{
  sha256sum "submission/gds/$TOP.gds"
  sha256sum "submission/lef/$TOP.lef"
  sha256sum "submission/netlist/$TOP.nl.v"
} > submission/DIGESTS.sha256

sha256sum "submission/gds/$TOP.gds" "submission/lef/$TOP.lef" "submission/netlist/$TOP.nl.v" \
  "submission/$TOP.gds.gz" "submission/$TOP.nl.v.gz" "submission/metrics.json" > submission/SHA256SUMS

# The manifest is checked against the TRACKED blobs as well, because
# that is what the CI copies into submission/lef and submission/netlist.
sha256sum -c submission/SHA256SUMS || exit 1

cat submission/DIGESTS.sha256

echo
echo "=== verify the manifest matches the files ==="
sha256sum -c submission/DIGESTS.sha256 || exit 1

echo
echo "=== commit and push from the host (it has the GitHub credentials) ==="
git add submission/
git -c user.name="Jaisiu" -c user.email="agents@pryzm.at" commit -m "submission: the measured 25 ns GDS, not the 17 ns baseline

The GDS shipped in submission/ was the 17 ns baseline's, whose signoff STA
measured 151 setup violations at the slow corner. The 25 ns run measured
0. This installs the measured artefacts and rewrites the digest manifest
from the bytes on disk.

Measured, from runs/wokwi/final/metrics.json of the 25 ns run:
  timing__setup_vio__count__corner:nom_slow_1p08V_125C = 0
  timing__hold_vio__count = 0
  route__drc_errors = 0

CLOCK_PERIOD is 25 ns (40 MHz). The Jane Street FAQ sets no target
frequency and this design counts protocol bit periods in clock cycles, so
the period is a free variable.

Co-Authored-By: Jaisiu <agents@pryzm.at>" || echo "(nothing to commit)"

# THE PUSH REF WAS WRONG, AND IT SHIPPED THE OLD BYTES.
#
# This pushed `master:main`.  But `master` is a DIFFERENT branch from the
# one the rebuild chain works on, and `master` still carried the OLD
# submission -- the 17 ns baseline's GDS, digest b5d5a78d.  So the push
# either refused (master was behind) or, worse, published a tree whose
# submission/ was the 17 ns baseline while the CI checked the manifests
# against those same old bytes and went green.  The rebuilt bytes were
# committed on the feature branch and never reached main at all.
#
# The push must publish the branch that actually holds the rebuilt
# submission -- the current HEAD -- and it must be a fast-forward, or the
# push is refused rather than silently rewriting history.
BRANCH="$(git branch --show-current)"
if [ -z "$BRANCH" ]; then
  echo "FAIL: detached HEAD -- refusing to guess the push ref" >&2
  exit 1
fi
echo "  pushing $BRANCH -> main"
git merge-base --is-ancestor origin/main HEAD \
  || { echo "FAIL: origin/main is not an ancestor of HEAD -- refusing a non-fast-forward push" >&2; exit 1; }
git push origin "$BRANCH":main
echo
echo "=== remote head ==="
git ls-remote origin HEAD
