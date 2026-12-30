#!/usr/bin/env bash
# density-foundry.sh -- run the FOUNDRY'S OWN density deck on a GDS.
#
# WHY THIS EXISTS.  The closure gate's density gate reads the local
# violation count out of photonip's density.json.  That tool compares the
# 800 um LOCAL windows against the GLOBAL band (0.35 for the metals),
# because the profile interface only carries one pair of numbers per layer.
#
# But the deck has TWO rules per layer, and they are different:
#
#   the global band  Mn.j 0.35 / Mn.k 0.60   (whole die)
#   the local band   MFil.h 0.25 / MFil.k 0.75   (per 800 x 800 um2)
#
# The foundry's own deck, read from the PDK's rule file:
#
#   ihp-sg13cmos5l: MFil_h = 0.25   <- the local rule for Metal1..4
#   ihp-sg13g2:     MFil_h = 0.25   <- identical
#
# The measured local minima on the closure GDS are 0.3103..0.3125 for
# Metal2/3/4, which PASS MFil.h (0.25) and FAIL the global band (0.35).
# So the "density failure" may be an artefact of measuring the local band
# against the global limit.
#
# This script settles it with the deck itself: it runs the PDK's own
# density.drc on the GDS and reads the verdict.  The deck's answer is the
# foundry's, not ours.
#
# Usage: density-foundry.sh <gds> [out-dir]
set -uo pipefail

GDS="${1:?usage: density-foundry.sh <gds> [out-dir]}"
OUT="${2:-/home/piotro/.jaisiu/density-foundry-$(date -u +%Y%m%dT%H%M%SZ)}"

PDK=/home/piotro/.jaisiu/workspace/tt-pdk-ci/ihp-sg13cmos5l
DECK="$PDK/libs.tech/klayout/tech/drc"
# tt-precheck:local carries KLayout 0.30.14.  The deck REQUIRES >= 0.29.11
# and the openlane2 image ships 0.29.10, which the deck refuses
# ("Minimum required KLayout version is 0.29.11") -- a SETUP failure, not
# a design failure.  0.30.14 is the version the project's own DRC runs
# used (docs/FOUNDRY-DRC.md).
IMAGE=tt-precheck:local

mkdir -p "$OUT"
echo "=== gds  = $GDS"
echo "=== sha  = $(sha256sum "$GDS" | cut -d' ' -f1)"
echo "=== out  = $OUT"

# --density_only runs ONLY the density rules of the PDK's own deck, with
# the deck's own limits (MFil.h 0.25 etc.).  --density_thr caps the
# thread count so it does not fight the flow runs for the host's cores.
#
# THE MEMORY CAP IS NOT OPTIONAL.  The deck's connectivity derivation on a
# 64 MB GDS grows to tens of gigabytes: measured on 2026-12-30, the
# container's klayout reached 57 GB RSS and the host went to 108/110 GB
# used, which starved every other job on the machine and put the three
# live flow runs within an OOM kill of dying (the host has already
# SIGKILLed two earlier detailed-routing attempts at exit 137).
#
# So the deck gets a hard cap, and the cap is set above what the deck
# actually needs (it peaked around 1.3 GB of *klayout-reported* memory)
# but far below what an unbounded run will take.  If the cap is hit, the
# run dies and says so -- which is the right outcome: a bounded, failed
# measurement is recoverable, and an OOM kill that takes the ASIC runs
# with it is not.
docker run --rm \
  --name "density-foundry-$$" \
  --memory 12g --memory-swap 12g \
  --cpus 8 \
  -v "$GDS":/work/in.gds:ro \
  -v "$DECK":/pdk/drc:ro \
  -v "$OUT":/work/out \
  -w /work \
  --entrypoint bash \
  "$IMAGE" \
  -lc '
    set -uo pipefail
    # The deck resolves its own relative includes, so run it from its
    # own directory with the PDK tree mounted the way it expects.
    cd /pdk/drc
    python3 run_drc.py \
      --path /work/in.gds \
      --topcell tt_um_jane_street \
      --run_dir /work/out \
      --density_only \
      --density_thr 8 \
      2>&1 | tail -60
  ' 2>&1 | tee "$OUT/run.log"

echo
echo "=== the deck's verdict ==="
for f in "$OUT"/*.lyrdb; do
  [ -f "$f" ] || continue
  n=$(python3 -c "
import xml.etree.ElementTree as ET,sys
try:
    r=ET.parse('$f').getroot()
    print(len(r.findall('.//item')))
except Exception:
    print('?')
" 2>/dev/null)
  echo "  $(basename "$f") -> $n items"
done
echo "=== density rule lines from the log ==="
grep -iE "MFil|AFil|GFil|TM1Fil|violation|density" "$OUT/run.log" 2>/dev/null | tail -25
