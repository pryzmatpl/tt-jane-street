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
TOP=tt_um_jane_street
PDK_SRC="$WS/tt-pdk-ci"
PDK_NAME=ihp-sg13cmos5l
STAGE=/tmp/precheck-js
PDK_STAGE=/tmp/precheck-js-pdk
LOG=/tmp/precheck-js.log

# The precheck image.  The name it used to carry,
# `photonip/openlane2:ihp-v3.0.0.dev23-klayout`, is not on the host — the
# host has the SAME openlane2 build under the TinyTapeout registry
# (`ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23`, 7.5 GB, id
# 0f09f8ac9da2).  A hard-coded image name that is not present makes
# `docker run` fail, and the script's failure mode was to print nothing
# and leave the precheck transcript bound to the OLD GDS.
#
# So the image is resolved from what the host actually has, with the
# preferred name tried first.
IMAGE=${PRECHECK_IMAGE:-}
if [ -z "$IMAGE" ]; then
  for candidate in \
    photonip/openlane2:ihp-v3.0.0.dev23-klayout \
    ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23 \
    openlane2:ihp-v3.0.0.dev23
  do
    if docker image inspect "$candidate" >/dev/null 2>&1; then
      IMAGE="$candidate"
      break
    fi
  done
fi
if [ -z "$IMAGE" ]; then
  echo "FAIL: no precheck image found on this host (set PRECHECK_IMAGE=...)" >&2
  echo "      candidates: photonip/openlane2:ihp-v3.0.0.dev23-klayout," >&2
  echo "                  ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23" >&2
  exit 1
fi
echo "precheck image: $IMAGE"

# THE STAGING WIPE MUST NOT RUN UNDER A LIVE PRECHECK.
#
# The guard further down (KEEP_RUNNING) stops `docker rm -f
# precheck-js-run` from killing a deck that is already running on the
# closure GDS -- but the staging it was written to protect came FIRST.
# `rm -rf "$STAGE"` and `rm -rf "$PDK_STAGE"` delete the two directories
# the running container has bind-mounted at /work and /pdk, so a rebuild
# chain that re-ran this script while the deck was mid-flight removed the
# GDS the deck was reading and the PDK tree it was about to read.  The
# deck then failed on missing input, and the transcript it was supposed
# to produce never appeared -- which is exactly the `precheck:
# inconclusive` the closure gate is stuck on.
#
# So the digest guard is computed BEFORE the staging, and the staging is
# skipped entirely when a precheck is already running on the same GDS
# digest.  That running deck IS the evidence the gate is waiting for.
PRECHECK_DIGEST="$(sha256sum "$REL/gds/$TOP.gds" 2>/dev/null | cut -d' ' -f1)"
RUNNING_DIGEST=""
if docker ps --filter name=precheck-js-run -q 2>/dev/null | grep -q .; then
  RUNNING_DIGEST="$(docker exec precheck-js-run sha256sum /work/gds/$TOP.gds 2>/dev/null | cut -d' ' -f1)"
fi
KEEP_RUNNING=0
if [ -n "$RUNNING_DIGEST" ] && [ "$RUNNING_DIGEST" = "$PRECHECK_DIGEST" ]; then
  KEEP_RUNNING=1
  echo "  -> a precheck is ALREADY RUNNING on the same GDS digest ($PRECHECK_DIGEST)"
  echo "  -> STAGING IS SKIPPED: its bind mounts (/work, /pdk) are LIVE."
fi

echo "=== staging the design ==="
if [ "$KEEP_RUNNING" -eq 0 ]; then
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
fi   # end of: if [ "$KEEP_RUNNING" -eq 0 ]  (staging is skipped under a live deck)

echo "=== launching precheck DETACHED ==="
rm -f "$LOG"
# THE TRAP THAT WAS PAID FOR ONCE.  `docker rm -f precheck-js-run` below
# KILLS a precheck that is already running.  The precheck takes tens of
# minutes on a 50 MB GDS, and a reconciler tick that re-ran the rebuild
# chain while the deck was still going would destroy the running deck,
# then start a second one -- so the work in flight was thrown away and the
# gate stayed `inconclusive` for another tick.  So an already-running
# precheck on the SAME GDS digest is LEFT ALONE: it is the evidence this
# tick is waiting for, and killing it destroys it.
#
# PRECHECK_DIGEST, RUNNING_DIGEST and KEEP_RUNNING are computed ABOVE,
# before the staging, because the staging deletes the running container's
# bind mounts.  They are not recomputed here.
if [ "$KEEP_RUNNING" -eq 0 ]; then
  echo "  -> no live precheck on this digest -- launching one"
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
else
  echo "  -> LEAVING THE RUNNING DECK ALONE -- it is the evidence the closure gate is waiting for."
  echo "  -> poll: docker logs -f precheck-js-run   (the writer updates the transcript on exit)"
fi

echo
echo "=== the transcript the closure gate reads ==="
# The gate's precheck gate reads ONE file and binds it BY DIGEST: the
# transcript must contain the sha256 of the GDS it actually ran on, or
# the gate says "exit 0, but the transcript is for a different GDS
# digest" — which is exactly the `inconclusive` it reported on
# 2026-12-30 (the transcript named b5d5a78d, the closure was 776e4e4d).
#
# So the transcript is written HERE, from the bytes the precheck ran on,
# with the digest spelled out.  It is written when the container exits,
# so the transcript always describes a COMPLETED precheck.
#
# The transcript is written by a detached watcher because the precheck
# takes tens of minutes on a 50 MB GDS and this script must not block.
GDS_DIGEST="$(sha256sum "$REL/gds/tt_um_jane_street.gds" | cut -d' ' -f1)"
TRANSCRIPT="$REPO/docs/precheck-25ns-transcript.txt"
echo "  gds digest = $GDS_DIGEST"
echo "  transcript = $TRANSCRIPT"

nohup setsid bash -c '
  LOG="'"$LOG"'"; TRANSCRIPT="'"$TRANSCRIPT"'"; DIGEST="'"$GDS_DIGEST"'"
  # `docker wait` blocks until the container EXITS and prints its exit
  # code.  It is used instead of a `docker ps` polling loop because that
  # loop had a STARTUP RACE: the writer could see the container before
  # the docker daemon had it in the running list, conclude "it is gone",
  # and write a transcript with an EMPTY PRECHECK_RC and a one-line log
  # — a transcript that looks like evidence and is not.
  RC=$(docker wait precheck-js-run 2>/dev/null)
  LOGS=$(docker logs precheck-js-run 2>&1)
  PRECHECK_RC=$(printf "%s\n" "$LOGS" | sed -n "s/^PRECHECK_RC=//p" | tail -1)

  # NEVER REPLACE A REAL TRANSCRIPT WITH A STUB.
  #
  # MEASURED 2026-12-30: the container was OOM-killed (exit 137) while
  # the host was also running the bloodspill die route, and this writer
  # replaced the 916-line COMMITTED transcript -- a real precheck, exit
  # 0, on the shipped bytes -- with a 12-line stub carrying an EMPTY
  # PRECHECK_RC and "can not get logs from container which is dead".
  #
  # That is the worst possible outcome for a transcript: the evidence is
  # gone AND the gate can no longer read a verdict.  So:
  #
  #   * a run that produced NO verdict (empty PRECHECK_RC) writes to a
  #     SEPARATE file and leaves the committed transcript alone; and
  #   * the previous transcript is kept as .pre-<stamp> either way, so
  #     no measurement is ever lost.
  #
  # The stub is still written, because "the precheck did not finish" is
  # itself a result the operator needs to see -- but it does not
  # REPLACE the evidence.
  if [ -z "$PRECHECK_RC" ]; then
    STUB="$TRANSCRIPT.failed-$RC-$(date -u +%Y%m%dT%H%M%SZ)"
    {
      echo "# TinyTapeout precheck FAILED (no verdict)"
      echo "# generated by tools/run_precheck_on_release.sh"
      echo "# gds        = '"$REL"'/gds/tt_um_jane_street.gds"
      echo "# gds sha256 = $DIGEST"
      echo "# image      = '"$IMAGE"'"
      echo "# container exit code = ${RC:-unknown}"
      echo "#"
      echo "# The container produced no PRECHECK_RC line.  Exit 137 is a"
      echo "# SIGKILL -- an OOM kill, not a precheck failure.  The previous"
      echo "# transcript was NOT replaced."
      echo "#"
      echo "# --- container log ---"
      printf "%s\n" "$LOGS"
      echo "# --- end of container log ---"
      echo "GDS_SHA256=$DIGEST"
      echo "PRECHECK_RC="
    } > "$STUB" 2>&1
    [ -f "$TRANSCRIPT" ] && cp -n "$TRANSCRIPT" "$TRANSCRIPT.pre-$(date -u +%Y%m%dT%H%M%SZ)" 2>/dev/null || true
    echo "precheck produced NO verdict; stub written to $STUB and the committed transcript left intact"
    exit 0
  fi

  [ -f "$TRANSCRIPT" ] && cp -n "$TRANSCRIPT" "$TRANSCRIPT.pre-$(date -u +%Y%m%dT%H%M%SZ)" 2>/dev/null || true
  {
    echo "# TinyTapeout precheck transcript"
    echo "# generated by tools/run_precheck_on_release.sh"
    echo "# gds        = '"$REL"'/gds/tt_um_jane_street.gds"
    echo "# gds sha256 = $DIGEST"
    echo "# image      = '"$IMAGE"'"
    echo "# container exit code = ${RC:-unknown}"
    echo "#"
    echo "# --- container log ---"
    printf "%s\n" "$LOGS"
    echo "# --- end of container log ---"
    echo "GDS_SHA256=$DIGEST"
    echo "PRECHECK_RC=${PRECHECK_RC:-}"
  } > "$TRANSCRIPT" 2>&1
  echo "precheck transcript written: $TRANSCRIPT (PRECHECK_RC=${PRECHECK_RC:-none})"
' > "$LOG.writer" 2>&1 < /dev/null &
echo "  writer pid = $!"
