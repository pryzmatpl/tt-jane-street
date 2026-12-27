#!/usr/bin/env bash
# reconcile.sh -- one tick of the overnight reconciler for the two Jane Street fronts.
#
# Prints a single line of JSON to stdout and appends the same line to
# tools/reconcile-state.jsonl. Exit 0 whenever the probe worked (a non-zero
# exit fails a cron run even when the reconciler did its job); exit 1 only
# when ssh to the host failed.
#
#   front 1 (ASIC) : runs/wokwi on prizm -- the 10000 um wire-cap probe flow
#                    gate = final/metrics.json:
#                      timing__setup_vio__count__corner:nom_slow_1p08V_125C == 0
#                      timing__hold_vio__count == 0
#   front 2 (FPGA) : fpga-jane-street/build/route1 -- nextpnr-xilinx routing
#                    gate = build/jane.fasm, then frames + bitstream

set -uo pipefail

SSH="ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  piotro@172.17.0.1"

STATE="/home/node/.jaisiu/workspace/tt-jane-street/tools/reconcile-state.jsonl"
mkdir -p "$(dirname "$STATE")" 2>/dev/null || true

OUT=$($SSH 'python3 -' <<'PYEOF' 2>/dev/null
import json, os, subprocess, glob

R = "/home/piotro/.jaisiu/workspace/tt-jane-street/runs/wokwi"
F = "/home/piotro/.jaisiu/workspace/fpga-jane-street/build"

def sh(cmd):
    try:
        return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=20).stdout.strip()
    except Exception:
        return ""

steps = sorted(d for d in os.listdir(R) if d[:1].isdigit()) if os.path.isdir(R) else []
d = {
    "step": steps[-1] if steps else "none",
    "nsteps": len(steps),
    "flow_alive": int(sh("pgrep -fc run_flow_on_host") or 0),
    "final": os.path.isfile(os.path.join(R, "final", "metrics.json")),
    "pnr_alive": int(sh("pgrep -fc nextpnr-xilinx") or 0),
    "fasm": os.path.isfile(os.path.join(F, "jane.fasm")),
    "bit": os.path.isfile(os.path.join(F, "jane.bit")),
}
if d["final"]:
    try:
        m = json.load(open(os.path.join(R, "final", "metrics.json")))
        for k, short in (
            ("timing__setup_vio__count__corner:nom_slow_1p08V_125C", "setup_vio_slow"),
            ("timing__hold_vio__count", "hold_vio"),
            ("timing__setup__wns__corner:nom_slow_1p08V_125C", "setup_wns_slow"),
            ("timing__hold__wns__corner:nom_fast_1p32V_m40C", "hold_wns_fast"),
        ):
            d[short] = m.get(k, "MISSING")
    except Exception as e:
        d["metrics_error"] = str(e)
else:
    # a step that has finished with a gate: did the flow raise an error?
    try:
        log = os.path.join(R, "flow.log")
        if os.path.isfile(log):
            tail = sh("tail -c 300 %s" % log).replace("\n", " ")[-200:]
            d["log_tail"] = tail
    except Exception:
        pass
print(json.dumps(d))
PYEOF
)

if [ -z "$OUT" ]; then
  echo "{\"ts\":\"$(date -u +%FT%TZ)\",\"ssh\":\"FAILED\"}" | tee -a "$STATE"
  exit 1
fi

echo "$OUT" | python3 -c '
import json,sys,datetime
d=json.loads(sys.stdin.read())
d["ts"]=datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
print(json.dumps(d))
' | tee -a "$STATE"
exit 0
