#!/usr/bin/env bash
# Run the TinyTapeout precheck against the GDS THIS BUILD PRODUCED.
#
# This is tools/run_precheck_on_release.sh with ONE change: the GDS comes
# from the run that finished, not from the release. Every other part -- the
# staging layout, the ciel PDK staging, the libs.tech/openlane link, the
# detached container, the layers_def probe -- is carried over unchanged,
# because those parts were the hard-won ones.
#
# The new GDS: /home/node/.jaisiu/workspace/tt-jane-street-lvs/gds/tt_um_jane_street.gds
# (64,127,886 bytes, written 15:58 by the flow that converged).
#
# It runs DETACHED in a named container, because the sg13cmos5l deck's
# connectivity derivation runs for tens of minutes on a 64 MB GDS and a
# short timeout kills the container mid-derivation with nothing in the log.
set -uo pipefail

WS=/home/node/.jaisiu/workspace
REPO="$WS/tt-jane-street"
REL="$WS/release/tt_um_jane_street"
NEWGDS="$WS/tt-jane-street-lvs/gds/tt_um_jane_street.gds"
PDK_SRC="$WS/tt-pdk-ci"
PDK_NAME=ihp-sg13cmos5l
STAGE=/tmp/precheck-new
PDK_STAGE=/tmp/precheck-new-pdk
LOG=/tmp/precheck-new.log

IMAGE=photonip/openlane2:ihp-v3.0.0.dev23-klayout

if [ ! -f "$NEWGDS" ]; then
  echo "NO NEW GDS at $NEWGDS -- refusing to fall back to the release's"
  exit 1
fi

echo "=== staging the design ==="
rm -rf "$STAGE"
mkdir -p "$STAGE/gds" "$STAGE/lef" "$STAGE/def"
cp "$NEWGDS" "$STAGE/gds/tt_um_jane_street.gds"
cp "$REL/lef/tt_um_jane_street.lef" "$STAGE/lef/"
cp "$REL/def/tt_um_jane_street.def" "$STAGE/def/"
cp "$REPO/info.yaml" "$STAGE/info.yaml"
cp "$REL/vh/tt_um_jane_street.vh" "$STAGE/gds/tt_um_jane_street.v"
cp -a "$REPO/tt-support-tools/tech" "$STAGE/tech"
cp -a "$REPO/tt-support-tools/precheck/tech-files" "$STAGE/tech-files"

echo "=== staging the PDK ==="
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

echo "=== the GDS under test ==="
ls -la "$STAGE/gds/tt_um_jane_street.gds"

echo "=== launching precheck DETACHED ==="
rm -f "$LOG"
docker rm -f precheck-new-run >/dev/null 2>&1 || true
docker run -d --name precheck-new-run \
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
echo "container: precheck-new-run"
echo "poll:     docker logs -f precheck-new-run"
