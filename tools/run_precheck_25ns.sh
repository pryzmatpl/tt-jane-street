#!/usr/bin/env bash
# Build the precheck image on the host and run the Tiny Tapeout precheck
# over the MEASURED 25 ns artefacts.
#
# WHY THIS IS RUN ON THE HOST
#
# The precheck needs the docker socket (it runs klayout inside a
# container) and the PDK tree at ~/.jaisiu/workspace/tt-pdk-ci. The
# container this agent runs in has neither in the right place.
#
# WHY THE 25 ns ARTEFACTS
#
# The precheck PASS recorded in the docs was measured on the 2026-12-26
# artefacts. The GDS that would actually be submitted is the 25 ns one
# (sha256 b5d5a78d...), whose signoff STA measured 0 setup violations.
# The competition's bar is "a passing GDS and precheck", so the precheck
# has to be measured on the artefact that is shipped.
#
# The precheck resolves paths relative to its CWD. Read the contract in
# tools/run_precheck.sh: with the CWD at <stage>/work, the DEF template is
# at <stage>/tech/<tech>/def (ONE level up, because the path starts with
# ".."), the GDS at <stage>/work/gds/, the LEF at <stage>/work/lef/, and
# the Verilog header at <stage>/work/gds/. The PDK root must expose BOTH
# ihp-sg13cmos5l AND ihp-sg13g2, because the DRC deck symlinks into
# ihp-sg13g2 and a root with only cmos5l makes the whole deck dangle --
# which looks exactly like a design failure.
set -uo pipefail

REPO="$HOME/.jaisiu/workspace/tt-jane-street"
PDK_SRC="$HOME/.jaisiu/workspace/tt-pdk-ci"
SRC="$HOME/.jaisiu/flow-reruns/t25ns/runs/wokwi/final"
TOP=tt_um_jane_street
PDK_NAME=ihp-sg13cmos5l
IMAGE=tt-precheck:local

STAGE=/tmp/precheck-25ns
PDK_STAGE=/tmp/precheck-25ns-pdk

echo "=== the artefacts under test ==="
GDS="$SRC/gds/$TOP.gds"
LEF="$SRC/lef/$TOP.lef"
VH="$SRC/vh/$TOP.vh"
for f in "$GDS" "$LEF" "$VH"; do
  [ -f "$f" ] || { echo "MISSING: $f"; exit 1; }
  ls -la --time-style=+%H:%M "$f"
done
sha256sum "$GDS" "$LEF"

echo
echo "=== build the precheck image ==="
cd "$REPO" || exit 1
if docker image inspect "$IMAGE" >/dev/null 2>&1; then
  echo "the image is already built"
else
  docker build -f tools/Dockerfile.precheck -t "$IMAGE" . 2>&1 | tail -15
fi
docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "IMAGE BUILD FAILED"; exit 1; }

echo
echo "=== staging ==="
rm -rf "$STAGE" "$PDK_STAGE"
mkdir -p "$STAGE/work/gds" "$STAGE/work/lef" "$STAGE/tech" "$STAGE/work/tech-files"

cp "$GDS" "$STAGE/work/gds/$TOP.gds"
cp "$LEF" "$STAGE/work/lef/$TOP.lef"
cp "$VH" "$STAGE/work/gds/$TOP.v"
cp "$REPO/info.yaml" "$STAGE/work/info.yaml"

cp -a "$REPO/tt-support-tools/tech/." "$STAGE/tech/"
cp -a "$REPO/tt-support-tools/precheck/tech-files/." "$STAGE/work/tech-files/"

echo
echo "=== staging the PDK (both PDKs, so the layers_def symlink resolves) ==="
mkdir -p "$PDK_STAGE"
CIEL_VER="$(ls -d "$PDK_SRC"/ciel/ihp-sg13/versions/*/ 2>/dev/null | head -1)"
if [ -n "$CIEL_VER" ]; then
  echo "ciel version: $CIEL_VER"
  for p in ihp-sg13cmos5l ihp-sg13g2; do
    [ -d "$CIEL_VER/$p" ] && { cp -a "$CIEL_VER/$p" "$PDK_STAGE/$p"; echo "  staged $p"; }
  done
fi
[ -d "$PDK_STAGE/$PDK_NAME" ] || { cp -a "$PDK_SRC/$PDK_NAME" "$PDK_STAGE/$PDK_NAME"; echo "  staged $PDK_NAME"; }
LTS="$PDK_STAGE/$PDK_NAME/libs.tech"
if [ -d "$LTS/librelane" ] && [ ! -e "$LTS/openlane" ]; then
  ln -sfn librelane "$LTS/openlane"
fi

echo
echo "=== launching the precheck DETACHED ==="
docker rm -f precheck-25ns >/dev/null 2>&1 || true
docker run -d --name precheck-25ns \
  -v "$STAGE:/work" \
  -v "$PDK_STAGE:/pdk" \
  -v "$REPO/tt-support-tools/precheck:/precheck" \
  -w /work/work \
  --entrypoint bash \
  -e PDK_ROOT=/pdk \
  -e PDK="$PDK_NAME" \
  "$IMAGE" -lc '
    cd /work/work
    L=/pdk/'"$PDK_NAME"'/libs.tech/klayout/tech/drc/rule_decks/layers_def.drc
    test -r "$L" && echo "layers_def RESOLVES" || echo "layers_def DANGLING"
    test -r ../tech/'"$PDK_NAME"'/def/tt_block_8x4_pgvdd.def && echo "the DEF template RESOLVES" || echo "the DEF template DANGLING"
    python3 /precheck/precheck.py --gds /work/work/gds/'"$TOP"'.gds --tech '"$PDK_NAME"'
    echo "PRECHECK_RC=$?"
  ' >/dev/null
echo "container: precheck-25ns"
echo "the log lands in $STAGE/../precheck-25ns.log"
docker logs precheck-25ns > /tmp/precheck-25ns.log 2>&1 &
echo "launched the log collector"
