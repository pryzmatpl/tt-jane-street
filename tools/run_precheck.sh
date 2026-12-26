#!/usr/bin/env bash
# Run the Tiny Tapeout precheck over a GDS, locally.
#
# This is the check that has NEVER run on this repository. The
# competition's submission bar is "a link to your public repository with
# your RTL, tests and a passing GDS/precheck", and the precheck has
# been skipped on every CI run because the gds job failed first.
#
# Three things have to be right, and all three are staging facts:
#
#   1. the precheck resolves paths RELATIVE TO ITS CWD, so the staging
#      directory has to contain:
#         tech/<tech>/def/tt_block_<tiles>_pgvdd.def   the template
#         tech-files/<name>.drc                        the small decks
#         <top>.gds, <top>.lef, <top>.v
#      and the GDS has to sit at <stage>/gds/<top>.gds with the LEF
#      beside it at <stage>/lef/<top>.lef;
#
#   2. the PDK's DRC deck %includes rule_decks/layers_def.drc, which in
#      the IHP PDK is a SYMLINK into ihp-sg13g2 -- so the PDK root must
#      expose BOTH ihp-sg13cmos5l AND ihp-sg13g2 at the same level. A
#      root with only cmos5l makes the symlink dangle and the whole DRC
#      deck fails to load, which looks like "the design fails DRC" and
#      is actually a setup failure;
#
#   3. the sg13cmos5l deck is SLOW -- tens of minutes on a 64 MB GDS --
#      so it runs detached and the log is polled.
#
# Usage:
#   tools/run_precheck.sh [gds] [lef]
set -uo pipefail

# The workspace root is resolved from the script's own location, so the
# script works from wherever it is run from and needs no path arguments
# for the PDK or the repo.
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(dirname "$HERE")"
WS="$(dirname "$REPO")"
PDK_SRC="$WS/tt-pdk-ci"
PDK_NAME=ihp-sg13cmos5l
TOP=tt_um_jane_street
IMAGE="${IMAGE:-tt-precheck:local}"

# The default is the RELEASED artefact, because that is the one whose
# verdict is unknown: the released GDS is the submission, and the
# precheck has never run on it. The current run's own GDS and LEF can
# be passed as the first and second arguments.
#
# The arguments are resolved relative to the CURRENT directory if they
# are not absolute.
REL="$WS/release/tt_um_jane_street"
GDS="${1:-$REL/gds/$TOP.gds}"
LEF="${2:-$REL/lef/$TOP.lef}"
case "$GDS" in /*) ;; *) GDS="$PWD/$GDS" ;; esac
case "$LEF" in /*) ;; *) LEF="$PWD/$LEF" ;; esac

STAGE=/tmp/precheck-run
PDK_STAGE=/tmp/precheck-run-pdk
LOG=/tmp/precheck-run.log

echo "=== the design under test ==="
ls -la "$GDS" || { echo "NO GDS at $GDS"; exit 1; }
ls -la "$LEF" || { echo "NO LEF at $LEF"; exit 1; }

echo
echo "=== staging the design ==="
rm -rf "$STAGE"
mkdir -p "$STAGE/gds" "$STAGE/lef" "$STAGE/def"
cp "$GDS" "$STAGE/gds/$TOP.gds"
cp "$LEF" "$STAGE/lef/$TOP.lef"
# The Verilog header check needs <gds_stem>.v next to the GDS.
for v in "$REPO/runs/wokwi/final/vh/$TOP.vh" \
         "$REPO/runs/wokwi/final/nl/$TOP.nl.v" \
         "$REPO/runs/wokwi/06-yosys-synthesis/$TOP.nl.v"; do
  if [ -f "$v" ]; then
    cp "$v" "$STAGE/gds/$TOP.v"
    echo "  the verilog header: $v"
    break
  fi
done
[ -f "$STAGE/gds/$TOP.v" ] || echo "  WARNING  no verilog header found; the syntax check will fail"
cp "$REPO/info.yaml" "$STAGE/info.yaml"
cp -a "$REPO/tt-support-tools/tech" "$STAGE/tech"
cp -a "$REPO/tt-support-tools/precheck/tech-files" "$STAGE/tech-files"

echo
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

echo
echo "=== launching precheck DETACHED ==="
rm -f "$LOG"
docker rm -f precheck-run >/dev/null 2>&1 || true
docker run -d --name precheck-run \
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
    python3 /precheck/precheck.py --gds /work/gds/'"$TOP"'.gds --tech '"$PDK_NAME"'
    echo "PRECHECK_RC=$?"
  ' >/dev/null
echo "container: precheck-run"
echo "log:      $LOG"
echo "poll:     docker logs -f precheck-run"
