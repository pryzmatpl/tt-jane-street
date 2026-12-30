#!/usr/bin/env bash
# reconciler-tick.sh -- ONE bounded tick of the tt-jane-street reconciler.
#
# WHY THIS IS A SCRIPT AND NOT PROSE.  The first version of this tick was
# an agent turn that had to decide what to check.  It overran the cron
# harness's 1800 s cap and was recorded as `error` -- the first failure
# since the job was restored.  A tick that can take 30 minutes is not a
# watchdog; it is a job.  So the CHECKING is deterministic and lives here,
# in a script that finishes in seconds, and the agent turn is reduced to
# reading this script's output and acting on it.
#
# What it does, in order:
#   1. runs the closure gate (the derived verdict) into a fresh run dir
#   2. probes the host for each run in flight: alive? advancing?
#   3. appends one JSON line to tools/reconcile-state.jsonl
#   4. prints a REPORT block that the agent turn reads
#
# It NEVER starts or kills anything.  That is the agent turn's job, and
# only when the report says a front is dead.
#
# Exit 0 whenever the probe worked.  A non-zero exit fails the cron run.
set -uo pipefail

WS=/home/node/.jaisiu/workspace
REPO=$WS/tt-jane-street
JREPO=$WS/jaisiu
HERE="$(cd "$(dirname "$0")" && pwd)"
STATE="$HERE/reconcile-state.jsonl"
SSH="ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  -o ConnectTimeout=15 \
  piotro@172.17.0.1"

STAMP=$(date -u +%Y%m%dT%H%M%SZ)
CLOSURE_DIR=$WS/closure-runs/tick-$STAMP

echo "=== 1. the closure gate ==="
CLOSURE_OUT=""
CLOSURE_RC=0
if [ -f "$JREPO/scripts/tt-jane-street-closure.mjs" ]; then
  mkdir -p "$CLOSURE_DIR"
  CLOSURE_OUT=$(node "$JREPO/scripts/tt-jane-street-closure.mjs" \
    --evidence "$WS" \
    --config "$JREPO/scripts/fixtures/tt-jane-street-closure.config.json" \
    --out "$CLOSURE_DIR" 2>&1) || CLOSURE_RC=$?
else
  CLOSURE_OUT="closure script missing"
  CLOSURE_RC=2
fi
echo "$CLOSURE_OUT"

echo
echo "=== 2. the host probe ==="
PROBE=$($SSH 'bash -s' 2>/dev/null <<'PROBEEOF'
set -uo pipefail
FR=/home/piotro/.jaisiu/flow-reruns
emit() { printf "%s\n" "$1"; }

# --- the converging run (the one with a config that is known to converge) ---
_conv_steps=$(ls "$FR/t25ns-conv/runs/wokwi" 2>/dev/null | grep -cE '^[0-9]' || true)
_conv_last=$(ls "$FR/t25ns-conv/runs/wokwi" 2>/dev/null | grep -E '^[0-9]' | tail -1 || true)
_conv_final=0
[ -f "$FR/t25ns-conv/runs/wokwi/final/metrics.json" ] && _conv_final=1
# the newest artefact the conv flow wrote, and how long ago
_conv_newest=$(find "$FR/t25ns-conv/runs/wokwi" -type f -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1)
_conv_epoch=$(printf '%s' "$_conv_newest" | cut -d' ' -f1)
_conv_age=-1
[ -n "$_conv_epoch" ] && _conv_age=$(( $(date +%s) - ${_conv_epoch%.*} ))
emit "CONV_STEPS=${_conv_steps:-0}"
emit "CONV_LAST=${_conv_last:-none}"
emit "CONV_FINAL=${_conv_final}"
emit "CONV_NEWEST_AGE_S=${_conv_age}"

# --- the probe-config DRT resume ---
_drt_steps=$(ls "$FR/t25ns/src/runs/wokwi" 2>/dev/null | grep -cE '^[0-9]' || true)
_drt_last=$(ls "$FR/t25ns/src/runs/wokwi" 2>/dev/null | grep -E '^[0-9]' | tail -1 || true)
_drt_final=0
[ -f "$FR/t25ns/runs/wokwi/final/metrics.json" ] && _drt_final=1
emit "DRT_STEPS=${_drt_steps:-0}"
emit "DRT_LAST=${_drt_last:-none}"
emit "DRT_FINAL=${_drt_final}"

# --- the live EDA processes ---
emit "OPENROAD_COUNT=$(ps -eo cmd | grep -E 'bin/openroad' | grep -v grep | wc -l)"
emit "LIBRELANE_COUNT=$(ps -eo cmd | grep -E 'python3 -m librelane' | grep -v grep | wc -l)"
emit "NEXTPNR_COUNT=$(ps -eo cmd | grep 'oxc7/libexec/nextpnr' | grep -v grep | wc -l)"
emit "LOAD=$(cut -d' ' -f1-3 /proc/loadavg)"

# --- the FPGA route: the live log is in ~/jane-route*-logs/, NOT in build/ ---
_fpga_log=""
_fpga_age=-1
for f in /home/piotro/jane-route*-logs/*.log; do
  [ -f "$f" ] || continue
  m=$(stat -c %Y "$f")
  if [ "$_fpga_age" -lt 0 ] || [ "$m" -gt "$_fpga_age" ]; then
    _fpga_age=$m
    _fpga_log="$f"
  fi
done
if [ -n "$_fpga_log" ]; then
  emit "FPGA_LOG=$_fpga_log"
  emit "FPGA_LOG_AGE_S=$(( $(date +%s) - $_fpga_age ))"
  emit "FPGA_ITER=$(tail -1 "$_fpga_log" 2>/dev/null | grep -oE 'iter=[0-9]+' | head -1)"
else
  emit "FPGA_LOG=none"
  emit "FPGA_LOG_AGE_S=-1"
  emit "FPGA_ITER=none"
fi
emit "FPGA_FASM=$(ls /home/piotro/.jaisiu/workspace/tt-jane-street/fpga/build/route*/jane.fasm 2>/dev/null | wc -l)"
emit "FPGA_BIT=$(ls /home/piotro/.jaisiu/workspace/tt-jane-street/fpga/build/jane.bit 2>/dev/null | wc -l)"
PROBEEOF
)

if [ -z "$PROBE" ]; then
  echo "PROBE: ssh to the host FAILED"
  PROBE="PROBE_FAILED=1"
fi
echo "$PROBE"

get() { printf '%s' "$PROBE" | grep "^$1=" | tail -1 | cut -d= -f2-; }

CONV_STEPS=$(get CONV_STEPS); CONV_LAST=$(get CONV_LAST); CONV_FINAL=$(get CONV_FINAL)
CONV_NEWEST_AGE_S=$(get CONV_NEWEST_AGE_S)
DRT_STEPS=$(get DRT_STEPS); DRT_LAST=$(get DRT_LAST); DRT_FINAL=$(get DRT_FINAL)
OPENROAD_COUNT=$(get OPENROAD_COUNT); LIBRELANE_COUNT=$(get LIBRELANE_COUNT)
NEXTPNR_COUNT=$(get NEXTPNR_COUNT)
FPGA_LOG=$(get FPGA_LOG); FPGA_LOG_AGE_S=$(get FPGA_LOG_AGE_S); FPGA_ITER=$(get FPGA_ITER)
FPGA_FASM=$(get FPGA_FASM); FPGA_BIT=$(get FPGA_BIT)

echo
echo "=== 3. the state line ==="
python3 - "$CLOSURE_DIR/closure.json" "$CONV_STEPS" "$CONV_LAST" "$CONV_FINAL" "$CONV_NEWEST_AGE_S" \
                  "$DRT_STEPS" "$DRT_LAST" "$DRT_FINAL" "$OPENROAD_COUNT" "$LIBRELANE_COUNT" \
                  "$NEXTPNR_COUNT" "$FPGA_LOG" "$FPGA_LOG_AGE_S" "$FPGA_ITER" "$FPGA_FASM" "$FPGA_BIT" <<'PY'
import json, os, sys, datetime

(closure_path, conv_steps, conv_last, conv_final, conv_age,
 drt_steps, drt_last, drt_final, openroad, librelane,
 nextpnr, fpga_log, fpga_age, fpga_iter, fpga_fasm, fpga_bit) = sys.argv[1:17]

def num(x, d=0):
    try:
        return int(x)
    except Exception:
        return d

line = {
    "ts": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "conv_steps": num(conv_steps),
    "conv_last": conv_last,
    "conv_final": conv_final == "1",
    "conv_newest_age_s": num(conv_age, -1),
    "drt_steps": num(drt_steps),
    "drt_last": drt_last,
    "drt_final": drt_final == "1",
    "openroad_count": num(openroad),
    "librelane_count": num(librelane),
    "nextpnr_count": num(nextpnr),
    "fpga_log": fpga_log,
    "fpga_log_age_s": num(fpga_age, -1),
    "fpga_iter": fpga_iter,
    "fpga_fasm": num(fpga_fasm),
    "fpga_bit": num(fpga_bit),
}

# The gate's verdict, read out of the artefact it wrote.
try:
    c = json.load(open(closure_path))
    line["closure_verdict"] = c.get("verdict")
    g = {x["id"]: x for x in c.get("gates", [])}
    line["closure_failed"] = sorted([k for k, v in g.items() if v.get("state") == "fail"])
    line["closure_uncovered"] = sorted([k for k, v in g.items() if v.get("state") in ("inconclusive", "not_run")])
except Exception as e:
    line["closure_verdict"] = "unreadable"
    line["closure_error"] = str(e)[:120]

state = os.path.join(os.path.dirname(os.path.abspath(__file__)), "reconcile-state.jsonl")
with open(state, "a") as f:
    f.write(json.dumps(line) + "\n")
print(json.dumps(line))
PY

echo
echo "=== 4. REPORT ==="
python3 - "$CLOSURE_DIR/closure.json" <<'PY'
import json, sys
try:
    c = json.load(open(sys.argv[1]))
    g = {x["id"]: x for x in c.get("gates", [])}
    failed = sorted(k for k, v in g.items() if v.get("state") == "fail")
    unc = sorted(k for k, v in g.items() if v.get("state") in ("inconclusive", "not_run"))
    print("CLOSURE: %s | failed: %s | uncovered: %s" % (c.get("verdict"), ",".join(failed) or "-", ",".join(unc) or "-"))
except Exception as e:
    print("CLOSURE: unreadable (%s)" % e)
PY
echo "CONV: steps=${CONV_STEPS:-0} last=${CONV_LAST:-none} final=${CONV_FINAL:-0} newest_age_s=${CONV_NEWEST_AGE_S:-?}"
echo "DRT:  steps=${DRT_STEPS:-0} last=${DRT_LAST:-none} final=${DRT_FINAL:-0}"
echo "PROCS: openroad=${OPENROAD_COUNT:-0} librelane=${LIBRELANE_COUNT:-0} nextpnr=${NEXTPNR_COUNT:-0}"
echo "FPGA: log_age_s=${FPGA_LOG_AGE_S:-?} iter=${FPGA_ITER:-none} fasm=${FPGA_FASM:-0} bit=${FPGA_BIT:-0}"

echo
echo "=== 5. WHAT THE AGENT TURN MUST DO ==="
cat <<'GUIDE'
- If CONV_FINAL=1 or DRT_FINAL=1  -> a run produced final/metrics.json.
  Run: bash /home/node/.jaisiu/workspace/tt-jane-street/tools/post-rebuild.sh <run-dir>
  where <run-dir> is /home/piotro/.jaisiu/flow-reruns/t25ns-conv/runs/wokwi or
  /home/piotro/.jaisiu/flow-reruns/t25ns/runs/wokwi.  Read its output.
- If CONV_NEWEST_AGE_S > 3600 and CONV_FINAL != 1  -> the conv flow is stuck
  or dead.  Check for a live process first.  If dead, relaunch with
  tools/launch-conv-25ns.sh on the host (detached, nohup setsid).
- If DRT_FINAL=0 and no openroad/librelane process is alive  -> the probe DRT
  is dead.  Relaunch with the resume command in the prompt (librelane image,
  -i runs/wokwi/45-openroad-stamidpnr-3/state_out.json).
- If FPGA_FASM=0 and nextpnr is alive and FPGA_LOG_AGE_S > 1800  -> the router
  is stuck.  Kill it and start ONE fresh route with placer sa, router router2,
  --threads 16, --freq 50 (see fpga/build.sh).
- If everything is alive and advancing  -> DO NOTHING.  Do not restart a run
  that is working.  Do not run the closure gate twice.  Do not wait.
- NEVER sleep for more than 60 s in one command, and never run a long
  analysis.  This tick must finish in under 5 minutes.
GUIDE

exit 0
