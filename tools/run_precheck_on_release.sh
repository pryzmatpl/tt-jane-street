#!/usr/bin/env bash
# Run TinyTapeout precheck against the RELEASED tt_um_jane_street artefacts.
#
# Why this script exists: the released GDS has never been run through
# TinyTapeout precheck, and precheck for ihp-sg13cmos5l runs the FULL
# ihp-sg13cmos5l.drc deck -- which includes the minimum-density rules the
# release documents as violated (M2/M3/M4/TM1).
#
# Three non-obvious things this has to get right:
#
# 1. Precheck resolves paths RELATIVE TO THE CWD, not to the script:
#      tech/<tech>/def/tt_block_<tiles>_pgvdd.def   (the boundary template)
#      tech-files/<name>.drc                        (the small decks)
#    so the staging dir must contain tech/, tech-files/ and info.yaml, and
#    the GDS must sit at <stage>/gds/<top>.gds with <stage>/lef/<top>.lef
#    beside it.
#
# 2. The PDK deck %includes rule_decks/layers_def.drc, which in the IHP PDK
#    is a SYMLINK to ../../../../../../ihp-sg13g2/libs.tech/... -- so the PDK
#    root must expose BOTH ihp-sg13cmos5l AND ihp-sg13g2 at the same level.
#    A root with only cmos5l makes the symlink dangle and the whole DRC deck
#    fails to load with "Unable to open file .../rule_decks//layers_def.drc",
#    which is a SETUP failure, not a design failure. It is easy to mistake
#    for "the design fails DRC".
#
# 3. The sg13cmos5l deck is SLOW. The connectivity derivation alone runs for
#    tens of minutes on a 64 MB GDS. Run it detached with nohup and poll the
#    log; do not run it under a short timeout, or the container is killed
#    mid-derivation and the log ends with no explanation.
#
# The Verilog header check needs <gds_stem>.v next to the GDS; that is the
# release's vh/tt_um_jane_street.vh.

set -uo pipefail

WS=/home/piotro/.jaisiu/workspace
REPO="$WS/tt-jane-street"
REL="$WS/release/tt_um_jane_street"
PDK_SRC="$WS/tt-pdk-ci"
PDK_NAME=ihp-sg13cmos5l
STAGE=/tmp/precheck-js
PDK_STAGE=/tmp/precheck-js-pdk
LOG=/tmp/precheck-js.log

IMAGE=photonip/openlane2:ihp-v3.0.0.dev23-klayout

echo "=== staging the design ==="
rm -rf "$STAGE"
mkdir -p "$STAGE/gds" "$STAGE/lef" "$STAGE/def"
cp "$REL/gds/tt_um_jane_street.gds" "$STAGE/gds/"
cp "$REL/lef/tt_um_jane_street.lef" "$STAGE/lef/"
cp "$REL/def/tt_um_jane_street.def" "$STAGE/def/"
cp "$REPO/info.yaml" "$STAGE/info.yaml"
cp "$REL/vh/tt_um_jane_street.vh" "$STAGE/gds/tt_um_jane_street.v"
cp -a "$REPO/tt-support-tools/tech" "$STAGE/tech"
cp -a "$REPO/tt-support-tools/precheck/tech-files" "$STAGE/tech-files"

echo "=== staging the PDK (both PDKs, so the layers_def symlink resolves) ==="
rm -rf "$PDK_STAGE"
mkdir -p "$PDK_STAGE"
CIEL_VER="$(ls -d "$PDK_SRC"/ciel/ihp-sg13/versions/*/ 2>/dev/null | head -1)"
if [ -n "$CIEL_VER" ]; then
  echo "ciel version: $CIEL_VER"
  for p in ihp-sg13cmos5l ihp-sg13g2; do
    [ -d "$CIEL_VER/$p" ] && { cp -a "$CIEL_VER/$p" "$PDK_STAGE/$p"; echo "  staged $p"; }
  done
fi
if [ ! -d "$PDK_STAGE/$PDK_NAME" ] && [ -d "$PDK_SRC/$PDK_NAME" ]; then
  cp -a "$PDK_SRC/$PDK_NAME" "$PDK_STAGE/$PDK_NAME"
  echo "  staged $PDK_NAME from $PDK_SRC"
fi
LTS="$PDK_STAGE/$PDK_NAME/libs.tech"
if [ -d "$LTS/librelane" ] && [ ! -e "$LTS/openlane" ]; then
  ln -sfn librelane "$LTS/openlane"
  echo "  linked libs.tech/openlane -> librelane"
fi

echo "=== launching precheck DETACHED ==="
rm -f "$LOG"
docker rm -f precheck-js-run >/dev/null 2>&1 || true
docker run -d --name precheck-js-run \
  --network none \
  -v "$STAGE:/work" \
  -v "$PDK_STAGE:/pdk" \
  -v "$REPO/tt-support-tools/precheck:/precheck" \
  -w /work \
  --entrypoint bash \
  -e "PDK_ROOT=/pdk" \
  -e "PDK=$PDK_NAME" \
  "$IMAGE" -lc '
    cd /work
    L=/pdk/'"$PDK_NAME"'/libs.tech/klayout/tech/drc/rule_decks/layers_def.drc
    test -r "$L" && echo "layers_def RESOLVES" || echo "layers_def DANGLING"
    python3 /precheck/precheck.py --gds /work/gds/tt_um_jane_street.gds --tech '"$PDK_NAME"'
    echo "PRECHECK_RC=$?"
  ' >/dev/null
echo "container: precheck-js-run"
echo "log:      $LOG"
echo "poll:     docker logs -f precheck-js-run   (or: tail -f $LOG)"
