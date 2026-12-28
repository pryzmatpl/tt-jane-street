#!/usr/bin/env bash
# Replace the stale TRACKED LEF blob with the measured 25 ns one, and
# make the install script do the same thing.
#
# WHY THIS EXISTS.
#
# The CI's custom-GDS job installs the submission artefacts with:
#
#   cp submission/tt_um_jane_street.lef submission/lef/tt_um_jane_street.lef
#
# -- it copies the TRACKED blob, not the decompressed one. The install
# script (tools/install-25ns-submission.sh) installed the measured 25 ns
# LEF into submission/lef/ and rewrote the digest manifests from it, but
# it never refreshed submission/tt_um_jane_street.lef itself. So the
# tracked blob was still the 17 ns baseline's LEF:
#
#   tracked      2c7febb33697ab7c89980e6a41fbe4762606a04113cdfee872e4e51bc9a9e278
#   25 ns, and
#   what the
#   manifests
#   record       2e386ca28a7b52149e506fcc38b8810acc75a0dfc3cb4929d4126c8e90062d7b
#
# The CI's digest check then read the stale blob and failed:
#
#   submission/lef/tt_um_jane_street.lef: FAILED
#   sha256sum: WARNING: 1 computed checksum did NOT match
#
# The artefact was right; the copy the CI makes was of the wrong file.
set -uo pipefail

R=/home/piotro/.jaisiu/workspace/tt-jane-street
S=/home/piotro/.jaisiu/flow-reruns/t25ns/runs/wokwi/final
TOP=tt_um_jane_street

echo "=== the 25 ns source LEF ==="
sha256sum "$S/lef/$TOP.lef"

echo
echo "=== the tracked blob, before ==="
sha256sum "$R/submission/$TOP.lef"

echo
echo "=== install the 25 ns LEF over the tracked blob ==="
cp "$S/lef/$TOP.lef" "$R/submission/$TOP.lef"
sha256sum "$R/submission/$TOP.lef"

echo
echo "=== the CI job's exact steps, in a scratch tree ==="
rm -rf /tmp/ci-sim
mkdir -p /tmp/ci-sim/submission
cp -r "$R/submission/." /tmp/ci-sim/submission/
cd /tmp/ci-sim || exit 1
mkdir -p submission/gds submission/lef submission/netlist
gunzip -c submission/$TOP.gds.gz  > submission/gds/$TOP.gds
gunzip -c submission/$TOP.nl.v.gz > submission/netlist/$TOP.nl.v
cp submission/$TOP.lef submission/lef/$TOP.lef

echo "--- the committed blobs ---"
sha256sum -c submission/SHA256SUMS || exit 1
echo
echo "--- the decompressed artefacts ---"
sha256sum -c submission/DIGESTS.sha256 || exit 1
echo
echo "CI SIMULATION PASSED"
