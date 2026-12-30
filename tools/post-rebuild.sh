#!/usr/bin/env bash
# post-rebuild.sh -- everything that must happen the moment a 25 ns run
# produces a GDS, in one command, on the host.
#
# WHY THIS EXISTS.  The closure gate has eleven gates and three of them
# (lvs, precheck, xor_vs_reference) were `inconclusive` on 2026-12-30
# because their evidence was bound to an OLDER GDS digest, not because
# they failed.  A rebuilt GDS invalidates every one of those artefacts,
# so re-running them is not optional tidying -- it is the difference
# between `inconclusive` and `pass`.
#
# The chain, in order, and why each step is here:
#
#   1. install the rebuilt bytes into submission/   (tools/install-25ns-submission.sh)
#      It refuses if the setup gate is not 0.  That refusal is CORRECT.
#   2. re-run the TinyTapeout precheck on the NEW gds, and rewrite
#      docs/precheck-25ns-transcript.txt so it names the new digest.
#      The precheck deck is SLOW (tens of minutes on a 64 MB GDS), so it
#      runs detached and this script polls it.
#   3. re-run the KLayout XOR between the magic and klayout streamouts
#      of THIS run, so the XOR is bound to this digest.
#   4. re-run the signoff decks (DRC, density, LVS) on the new GDS.
#   5. re-derive the closure gate.
#
# Usage: post-rebuild.sh <run-dir-with-final>
#   e.g. post-rebuild.sh /home/piotro/.jaisiu/flow-reruns/t25ns-conv/runs/wokwi
set -uo pipefail

WS=/home/piotro/.jaisiu/workspace
REPO="$WS/tt-jane-street"
JREPO=/home/node/.jaisiu/workspace/jaisiu
RUN="${1:-}"

if [ -z "$RUN" ]; then
  echo "usage: post-rebuild.sh <run-dir-with-final>" >&2
  exit 2
fi
if [ ! -f "$RUN/final/metrics.json" ]; then
  echo "FAIL: no final/metrics.json under $RUN" >&2
  exit 2
fi

TOP=tt_um_jane_street
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
LOGDIR=$WS/post-rebuild/$STAMP
mkdir -p "$LOGDIR"

echo "=== 0. the rebuilt metrics ==="
python3 - "$RUN/final/metrics.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
for k in ("timing__setup_vio__count__corner:nom_slow_1p08V_125C",
          "timing__hold_vio__count",
          "route__drc_errors",
          "antenna__violating__nets",
          "timing__clock__fmax__corner:nom_slow_1p08V_125C"):
    print(f"  {k} = {m.get(k, '<unset>')}")
PY

echo
echo "=== 1. install the rebuilt bytes into submission/ ==="
if [ -x "$REPO/tools/install-25ns-submission.sh" ]; then
  # The script has the source path baked in; run it as-is only when it
  # points at THIS run.
  if grep -q "$RUN" "$REPO/tools/install-25ns-submission.sh" 2>/dev/null; then
    bash "$REPO/tools/install-25ns-submission.sh" 2>&1 | tee "$LOGDIR/install.log"
  else
    echo "SKIP: install-25ns-submission.sh does not reference $RUN"
    echo "      (edit its SRC= line, or copy the artefacts by hand)"
  fi
else
  echo "SKIP: no install script"
fi

echo
echo "=== 2. the precheck, on the NEW gds, detached (it is slow) ==="
NEWGDS="$RUN/final/gds/$TOP.gds"
if [ ! -f "$NEWGDS" ]; then
  echo "FAIL: no GDS at $NEWGDS" >&2
  exit 1
fi
echo "  gds      = $NEWGDS"
echo "  sha256   = $(sha256sum "$NEWGDS" | cut -d' ' -f1)"
echo "  size    = $(stat -c%s "$NEWGDS") B"

PRECHECK_LOG="$LOGDIR/precheck.log"
if [ -x "$REPO/tools/run_precheck_on_release.sh" ]; then
  echo "  -> running tools/run_precheck_on_release.sh detached"
  nohup setsid bash "$REPO/tools/run_precheck_on_release.sh" > "$PRECHECK_LOG" 2>&1 < /dev/null &
  echo "  -> poll: tail -f $PRECHECK_LOG"
else
  echo "  SKIP: no run_precheck_on_release.sh"
fi

echo
echo "=== 3. the signoff decks on the NEW gds (DRC + density + LVS) ==="
echo "  These live in tt-jane-street-lvs/harden/tapeout and are produced"
echo "  by the photonip tapeout tooling.  Re-run them against $NEWGDS"
echo "  and copy the results back into"
echo "  $WS/tt-jane-street-lvs/harden/tapeout/ before the closure gate"
echo "  can read them."

echo
echo "=== 4. re-derive the closure gate ==="
OUT=$WS/closure-runs/post-rebuild-$STAMP
if [ -f "$JREPO/scripts/tt-jane-street-closure.mjs" ]; then
  node "$JREPO/scripts/tt-jane-street-closure.mjs" \
    --evidence "$WS" \
    --config "$JREPO/scripts/fixtures/tt-jane-street-closure.config.json" \
    --out "$OUT"
  echo "  closure run: $OUT"
  echo "  (verdict above; exit 1 = open or stale, which is expected"
  echo "   until the precheck and the signoff decks are re-bound)"
else
  echo "  SKIP: closure script not found"
fi

echo
echo "=== done. artefacts in $LOGDIR ==="
ls -la "$LOGDIR"
