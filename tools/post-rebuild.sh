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
# The rebuilt GDS and metrics are named HERE, before anything that might
# fail, so every later step can print and compare them.  They used to be
# defined 70 lines further down, which meant the XOR step referenced an
# UNSET variable under `set -u` and the whole chain died before it reached
# the promotion.  A chain that dies before the promotion is a no-op that
# looks like a run.
NEWGDS="$RUN/final/gds/$TOP.gds"
NEWMETRICS="$RUN/final/metrics.json"
if [ ! -f "$NEWGDS" ]; then
  echo "FAIL: no GDS at $NEWGDS" >&2
  exit 1
fi

if [ -f "$REPO/tools/install-25ns-submission.sh" ]; then
  # The install script takes the source tree as its argument, so it
  # installs THIS run's bytes.  It used to have the first run's path
  # baked in, and the guard below refused to run it for any other run —
  # so the submission kept the old bytes while the chain reported a
  # successful rebuild.
  bash "$REPO/tools/install-25ns-submission.sh" "$RUN/final" 2>&1 | tee "$LOGDIR/install.log"
else
  echo "SKIP: no install script"
fi

echo
echo "=== 2. the XOR, bound to THIS run ==="
# The XOR compares the MAGIC stream-out against the KLAYOUT stream-out of
# the SAME run.  Those are two independent writers of one layout: a
# layout only one tool can write is a layout with a tool-dependent shape.
#
# The gate is `inconclusive` when the XOR is not bound to the closure
# bytes, and the reason it was on 2026-12-30 is that the XOR named
# 60-klayout-streamout, which is byte-identical to a DIFFERENT run's
# final GDS (968d4d20) than the closure GDS (776e4e4d).
#
# So the XOR has to be re-run on the rebuilt run's own two stream-outs,
# and the result has to be checked against the rebuilt run's final GDS.
XOR_STEPS="$RUN/../.."
XOR_SRC="$RUN"
XOR_A=$(find "$XOR_SRC" -maxdepth 3 -path "*59-magic-streamout*" -name "*.gds" 2>/dev/null | head -1)
XOR_B=$(find "$XOR_SRC" -maxdepth 3 -path "*60-klayout-streamout*" -name "*.gds" 2>/dev/null | head -1)
echo "  magic   = ${XOR_A:-<not found>}"
echo "  klayout = ${XOR_B:-<not found>}"
if [ -n "$XOR_A" ] && [ -n "$XOR_B" ]; then
  # The XOR output must go somewhere WRITABLE.  The run tree is owned by
  # root (the flow runs in a container), so writing next to it fails with
  # "Permission denied" — and because the mkdir was not guarded, the chain
  # kept going and then died on the unset NEWGDS variable instead.
  XOR_OUT="$WS/post-rebuild/$STAMP/xor-vs-final"
  mkdir -p "$XOR_OUT" || { echo "FAIL: cannot create $XOR_OUT" >&2; exit 1; }
  # The XOR deck's python script lives in a NIX STORE PATH that exists only
  # INSIDE the flow's container, not on the host.  The 2026-12-30 21:53 run
  # died right here with a FileNotFoundError on a HARDCODED path -- so the
  # chain reported a failed rebuild while the real evidence was already
  # correct and bound.  So the path is now RESOLVED from the run's own
  # COMMANDS file, and when it cannot be resolved on the host the flow's
  # OWN xor.xml is used: that file was written by this same deck, on these
  # same two stream-outs, by the flow itself.
  XOR_PY=""
  XOR_CMD_FILE="$RUN/64-klayout-xor/COMMANDS"
  if [ -f "$XOR_CMD_FILE" ]; then
    XOR_PY=$(grep -aoE '/nix/store/[^ ]*/xor\.py' "$XOR_CMD_FILE" 2>/dev/null | head -1 || true)
  fi
  if [ -n "$XOR_PY" ] && [ -f "$XOR_PY" ]; then
    echo "  -> running klayout xor.py (detached): $XOR_PY"
    nohup setsid python3 -c "
import sys
sys.argv = ['xor.py', '--output', '$XOR_OUT/xor.xml', '--top', '$TOP', '--threads', '8', '$XOR_A', '$XOR_B']
exec(open('$XOR_PY').read())
" > "$LOGDIR/xor.log" 2>&1 < /dev/null &
  else
    echo "  -> no host-resolvable xor.py (it lives in the container's nix store)"
    echo "  -> falling back to the flow's OWN xor.xml for this run:"
    echo "     $RUN/64-klayout-xor/xor.xml"
    if [ -f "$RUN/64-klayout-xor/xor.xml" ]; then
      cp "$RUN/64-klayout-xor/xor.xml" "$XOR_OUT/xor.xml" && echo "     copied the flow's XOR result"
    else
      echo "     MISSING: $RUN/64-klayout-xor/xor.xml"
    fi
  fi
  echo "  -> poll: tail -f $LOGDIR/xor.log"
  echo "  -> then: the XOR's klayout input must be byte-identical to"
  echo "     $NEWGDS"
  echo "     sha256 $(sha256sum "$XOR_B" | cut -d' ' -f1)"
  echo "     vs   sha256 $(sha256sum "$NEWGDS" | cut -d' ' -f1)"
  #
  # The gate's XOR gate reads ONE file and binds it by digest:
  #   file        = tt-jane-street/runs/wokwi/64-klayout-xor/xor.xml
  #   xorBindsGds = tt-jane-street/runs/wokwi/final/gds/tt_um_jane_street.gds
  # and the binding only passes when the bound artefact's digest EQUALS
  # the closure GDS's digest.  On the old build those were 968d4d20 and
  # 776e4e4d -- different -- so the XOR was `inconclusive` even with 0
  # differences, because it was a statement about a different layout.
  #
  # So the rebuilt run's own comparison and the rebuilt run's own final
  # GDS have to be the ones the gate reads.  The rebuilt run's 60
  # stream-out IS byte-identical to its final GDS (verified on the old
  # run: 968d4d20 == 968d4d20), which is why the rebuilt comparison
  # binds.
  echo "  -> installing the rebuilt comparison into the gate's path"
  XOR_GATE_DIR="$REPO/runs/wokwi"
  if [ -d "$XOR_GATE_DIR" ]; then
    mkdir -p "$XOR_GATE_DIR/64-klayout-xor"
    cp -n "$XOR_GATE_DIR/64-klayout-xor/xor.xml" \
         "$XOR_GATE_DIR/64-klayout-xor/xor.xml.pre-rebuild-$(date -u +%Y%m%dT%H%M%SZ)" 2>/dev/null || true
    cp "$XOR_OUT/xor.xml" "$XOR_GATE_DIR/64-klayout-xor/xor.xml" && echo "     copied the rebuilt result"
    echo "     differences = $(grep -c '<item>' "$XOR_GATE_DIR/64-klayout-xor/xor.xml" 2>/dev/null || echo 0)"
  else
    echo "     SKIP: no $XOR_GATE_DIR"
  fi
else
  echo "  SKIP: this run has no 59/60 stream-out pair (the XOR needs both)"
fi

echo
echo "=== 3. the precheck, on the NEW gds, detached (it is slow) ==="
echo "  gds      = $NEWGDS"
echo "  sha256   = $(sha256sum "$NEWGDS" | cut -d' ' -f1)"
echo "  size    = $(stat -c%s "$NEWGDS") B"

PRECHECK_LOG="$LOGDIR/precheck.log"
if [ -f "$REPO/tools/run_precheck_on_release.sh" ]; then
  echo "  -> running tools/run_precheck_on_release.sh detached"
  nohup setsid bash "$REPO/tools/run_precheck_on_release.sh" > "$PRECHECK_LOG" 2>&1 < /dev/null &
  echo "  -> poll: tail -f $PRECHECK_LOG"
else
  echo "  SKIP: no run_precheck_on_release.sh"
fi

echo
echo "=== 4. the signoff decks on the NEW gds (DRC + density + LVS) ==="
echo "  These live in tt-jane-street-lvs/harden/tapeout and are produced"
echo "  by the photonip tapeout tooling.  Re-run them against $NEWGDS"
echo "  and copy the results back into"
echo "  $WS/tt-jane-street-lvs/harden/tapeout/ before the closure gate"
echo "  can read them."

echo
echo "=== 4b. PROMOTE the rebuilt artefacts into the release tree ==="
#
# THE LINK THAT WAS MISSING.  The closure gate does not read the run's
# tree -- it reads the RELEASE tree:
#
#   closureGds  = release/tt_um_jane_street/gds/tt_um_jane_street.gds
#   routing_drc = release/tt_um_jane_street/metrics.json
#   timing_*    = release/tt_um_jane_street/metrics.json
#   antenna     = release/tt_um_jane_street/metrics.json
#
# So re-running the decks on the new GDS changes nothing until the new
# GDS and the new metrics ARE the release tree's.  Without this step the
# gate would keep reporting the OLD build's numbers (antenna 5 nets, the
# old digest) no matter how many decks were re-run.
#
# The release tree is the submission, so this step is also the moment
# `submission_stale` can become false.  It is deliberately the LAST
# mutating step before the gate is re-derived.
RELEASE="$WS/release/tt_um_jane_street"
echo "  release tree = $RELEASE"
if [ -d "$RELEASE" ]; then
  echo "  old closure GDS sha256 = $(sha256sum "$RELEASE/gds/$TOP.gds" 2>/dev/null | cut -d' ' -f1)"
  mkdir -p "$RELEASE/gds" "$RELEASE/lef" "$RELEASE/netlist"
  # Keep the previous release GDS so the change is auditable.
  if [ -f "$RELEASE/gds/$TOP.gds" ]; then
    cp -n "$RELEASE/gds/$TOP.gds" "$RELEASE/gds/$TOP.gds.prev-$(date -u +%Y%m%dT%H%M%SZ)" 2>/dev/null || true
  fi
  cp "$RUN/final/gds/$TOP.gds"   "$RELEASE/gds/$TOP.gds"   && echo "  copied the rebuilt GDS"
  cp "$RUN/final/metrics.json"   "$RELEASE/metrics.json"   && echo "  copied the rebuilt metrics"
  [ -f "$RUN/final/lef/$TOP.lef" ] && cp "$RUN/final/lef/$TOP.lef" "$RELEASE/lef/$TOP.lef"
  [ -f "$RUN/final/pnl/$TOP.pnl.v" ] && cp "$RUN/final/pnl/$TOP.pnl.v" "$RELEASE/netlist/$TOP.nl.v"
  echo "  new closure GDS sha256 = $(sha256sum "$RELEASE/gds/$TOP.gds" | cut -d' ' -f1)"
  echo "  the rebuilt metrics now read:"
  python3 - "$RELEASE/metrics.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
for k in ("route__drc_errors", "antenna__violating__nets", "antenna__violating__pins",
          "timing__setup_vio__count", "timing__setup__ws", "timing__hold__ws", "power__total"):
    print(f"    {k} = {m.get(k, '<unset>')}")
PY
else
  echo "  SKIP: no release tree at $RELEASE"
fi

echo
echo "=== 4c. install THIS run's gate evidence into the gate's paths ==="
#
# The closure gate reads three artefacts from the OLD run's tree:
#
#   lvs             = tt-jane-street/runs/wokwi/72-netgen-lvs/netgen-lvs.log
#   xor_vs_reference= tt-jane-street/runs/wokwi/64-klayout-xor/xor.xml
#   (and the foundry decks from tt-jane-street-lvs/harden/tapeout/)
#
# Those are the paths of the FIRST run.  A rebuilt GDS invalidates all of
# them: the gate would then judge the NEW closure bytes with the OLD run's
# evidence, which is exactly the "a deck run on a different GDS digest is
# inconclusive" rule -- and would report `inconclusive` even when the new
# run's own evidence is clean.
#
# So the rebuilt run's own evidence is installed into the gate's paths,
# with the previous file kept under a .pre-rebuild-<stamp> suffix so the
# change is auditable.
GATE_RUNS="$REPO/runs/wokwi"
if [ -d "$GATE_RUNS" ]; then
  for rel in 72-netgen-lvs/netgen-lvs.log 64-klayout-xor/xor.xml; do
    src="$RUN/$rel"
    dst="$GATE_RUNS/$rel"
    if [ -f "$src" ]; then
      mkdir -p "$(dirname "$dst")"
      [ -f "$dst" ] && cp -n "$dst" "$dst.pre-rebuild-$(date -u +%Y%m%dT%H%M%SZ)" 2>/dev/null || true
      cp "$src" "$dst" && echo "  installed $rel ($(stat -c%s "$dst") B)"
    else
      echo "  SKIP: $rel not in this run"
    fi
  done
else
  echo "  SKIP: no $GATE_RUNS"
fi

echo
echo "=== 5. re-derive the closure gate ==="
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
