#!/usr/bin/env bash
# Run the Tiny Tapeout precheck over a GDS, locally.
#
# This is the check that has NEVER run on this repository. The
# competition's submission bar is "a link to a public repository with
# their RTL, tests and a passing GDS and precheck", and the precheck
# has been skipped on every CI run because the gds job failed first.
#
# THE STAGING CONTRACT
#
# The precheck resolves paths RELATIVE TO ITS CWD, and the contract is
# easy to get wrong. Read from the precheck's own source:
#
#   precheck.py:
#     def_root    = "../tech/{tech}/def"
#     template_def = f"{def_root}/tt_block_{tiles}_pgvdd.def"
#     gds_dir     = os.path.dirname(gds_stem)
#     lef_file    = gds_stem + ".lef"
#     lef_file_alt = os.path.join(gds_dir, "..", "lef", <name>.lef)
#
# So, with the CWD at <stage>/work:
#
#   * the DEF template is at <stage>/tech/<tech>/def/... -- ONE LEVEL
#     ABOVE the working directory, because the path starts with "..";
#   * the GDS is at <stage>/work/gds/<top>.gds;
#   * the LEF is at <stage>/work/lef/<top>.lef, which is where
#     lef_file_alt looks;
#   * the Verilog header is at <stage>/work/gds/<top>.v, because
#     verilog_file = gds_stem + ".v" and gds_stem is the GDS's path
#     WITHOUT its extension.
#
# Getting the first one wrong is how the pin check and the boundary
# check failed on 2026-12-11 with "No such file or directory:
# '../tech/ihp-sg13cmos5l/def/tt_block_8x4_pgvdd.def'" -- a harness
# failure that looks exactly like a design failure, and that hid the
# pin check entirely.
#
# The PDK's DRC deck %includes rule_decks/layers_def.drc, which in the
# IHP PDK is a SYMLINK into ihp-sg13g2 -- so the PDK root must expose
# BOTH ihp-sg13cmos5l AND ihp-sg13g2 at the same level. A root with
# only cmos5l makes the symlink dangle and the whole DRC deck fails
# to load, which also looks like "the design fails DRC".
#
# Usage:
#   tools/run_precheck.sh [gds] [lef]
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(dirname "$HERE")"
WS="$(dirname "$REPO")"
PDK_SRC="$WS/tt-pdk-ci"
PDK_NAME=ihp-sg13cmos5l
TOP=tt_um_jane_street
IMAGE="${IMAGE:-tt-precheck:local}"

# The default is the RELEASED artefact, because that is the one whose
# verdict is unknown: the released GDS is the submission, and the
# precheck has never run on it.
REL="$WS/release/tt_um_jane_street"
GDS="${1:-$REL/gds/$TOP.gds}"
LEF="${2:-$REL/lef/$TOP.lef}"
case "$GDS" in /*) ;; *) GDS="$PWD/$GDS" ;; esac
case "$LEF" in /*) ;; *) LEF="$PWD/$LEF" ;; esac

STAGE=/tmp/precheck-run
PDK_STAGE=/tmp/precheck-run-pdk

echo "=== the design under test ==="
ls -la "$GDS" || { echo "NO GDS at $GDS"; exit 1; }
ls -la "$LEF" || { echo "NO LEF at $LEF"; exit 1; }

echo
echo "=== staging ==="
rm -rf "$STAGE"
mkdir -p "$STAGE/work/gds" "$STAGE/work/lef" "$STAGE/work/def"

# The design.
cp "$GDS" "$STAGE/work/gds/$TOP.gds"
cp "$LEF" "$STAGE/work/lef/$TOP.lef"
cp "$REPO/info.yaml" "$STAGE/work/info.yaml"

# The Verilog header: the precheck looks for <gds_stem>.v, which is the
# GDS's path with the extension removed.
for v in "$REPO/runs/wokwi/final/vh/$TOP.vh" \
         "$REPO/runs/wokwi/06-yosys-synthesis/$TOP.nl.v" \
         "$REPO/runs/wokwi/final/nl/$TOP.nl.v"; do
  if [ -f "$v" ]; then
    cp "$v" "$STAGE/work/gds/$TOP.v"
    echo "  the verilog header: $v"
    break
  fi
done
[ -f "$STAGE/work/gds/$TOP.v" ] || echo "  WARNING  no verilog header found; the syntax check will fail"

# The tech templates and the small DRC decks.
#
# tech/ goes at the STAGE ROOT, because the precheck's template path
# starts with "../tech/" -- one level above the working directory.
mkdir -p "$STAGE/tech" "$STAGE/work/tech-files"
cp -a "$REPO/tt-support-tools/tech/." "$STAGE/tech/"
cp -a "$REPO/tt-support-tools/precheck/tech-files/." "$STAGE/work/tech-files/"
echo "  tech/:      $STAGE/tech (the precheck looks in ../tech)"
echo "  tech-files/: $STAGE/work/tech-files"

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
docker rm -f precheck-run >/dev/null 2>&1 || true
docker run -d --name precheck-run \
  -v "$STAGE:/work" \
  -v "$PDK_STAGE:/pdk" \
  -v "$REPO/tt-support-tools/precheck:/precheck" \
  -w /work/work \
  --entrypoint bash \
  -e "PDK_ROOT=/pdk" \
  -e "PDK=$PDK_NAME" \
  "$IMAGE" -lc '
    cd /work/work
    L=/pdk/'"$PDK_NAME"'/libs.tech/klayout/tech/drc/rule_decks/layers_def.drc
    test -r "$L" && echo "layers_def RESOLVES" || echo "layers_def DANGLING"
    test -r ../tech/'"$PDK_NAME"'/def/tt_block_8x4_pgvdd.def && echo "the DEF template RESOLVES" || echo "the DEF template DANGLING"
    python3 /precheck/precheck.py --gds /work/work/gds/'"$TOP"'.gds --tech '"$PDK_NAME"'
    echo "PRECHECK_RC=$?"
  ' >/dev/null
echo "container: precheck-run"
echo "poll:      docker logs -f precheck-run"
