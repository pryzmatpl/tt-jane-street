#!/usr/bin/env bash
# reconcile.sh -- one tick of the overnight reconciler for the two Jane Street fronts.
#
# Prints a single line of JSON to stdout and appends the same line to
# tools/reconcile-state.jsonl. Exit 0 whenever the probe worked (a non-zero
# exit fails a cron run even when the reconciler did its job); exit 1 only
# when ssh to the host failed.
#
#   front 1 (ASIC) : the SHIPPED artefact, submission/metrics.json
#                    gate = timing__setup_vio__count__corner:nom_slow_1p08V_125C == 0
#                            timing__hold_vio__count == 0
#   front 2 (FPGA) : the repository's own fpga/build/route2 -- nextpnr-xilinx
#                    gate = build/route2/jane.fasm, then frames + bitstream
#
# WHAT CHANGED, AND WHY IT MATTERED
#
# Both paths used to be stale, and the numbers this printed were the
# wrong ones:
#
#   * The ASIC front watched runs/wokwi/final/metrics.json.  That is the
#     17 ns BASELINE run -- the one with 151 setup violations -- not the
#     25 ns run that closes timing and is what submission/ actually
#     ships.  So the monitor reported setup_vio_slow = 151 forever, and
#     a reader reasonably concluded the chip had not closed.  It had:
#     the shipped metrics.json has 0 setup and 0 hold violations, +0.6722 ns
#     of slack and 41.1052 MHz.
#
#   * The FPGA front watched fpga-jane-street/build/jane.fasm, in a
#     sibling workspace OUTSIDE the repository, and never the route2
#     directory that is actually being routed.  It also counted
#     nextpnr processes with pgrep -fc, which counts the pgrep itself.
#
# So the monitor now reads the artefact that is shipped and the build
# directory that is live.
set -uo pipefail

SSH="ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  piotro@172.17.0.1"

# The state file lives in the REPOSITORY, and it is written by whichever
# machine runs the tick.  The host's tree is a SEPARATE checkout with
# its own path, so the path is derived from the script's own location
# rather than hard-coded to one machine's prefix.
HERE="$(cd "$(dirname "$0")" && pwd)"
STATE="$HERE/reconcile-state.jsonl"
mkdir -p "$(dirname "$STATE")" 2>/dev/null || true

OUT=$($SSH 'python3 -' <<'PYEOF' 2>/dev/null
import json, os, subprocess

# The REPOSITORY's own tree.  The FPGA front moved into the repository,
# so this is now the same tree the bitstream is built from.
REPO = "/home/piotro/.jaisiu/workspace/tt-jane-street"
# The SHIPPED artefact: the 25 ns run, committed under submission/.
SUB = os.path.join(REPO, "submission")
# The live FPGA build.
BUILD = os.path.join(REPO, "fpga", "build")
def sh(cmd):
    try:
        return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=20).stdout.strip()
    except Exception:
        return ""

# WHICH route directory is live.  There are several (route1 is dead, route2
# diverged and was killed, route3 carries --router2-cong-mult 1.3), and
# hard-coding one of them is how this monitor went wrong the first time.
# Pick the most recently MODIFIED nextpnr.log, and say which one it is.
_route = ""
_best = -1
try:
    for name in sorted(os.listdir(BUILD)):
        if not name.startswith("route"):
            continue
        lg = os.path.join(BUILD, name, "nextpnr.log")
        if os.path.isfile(lg):
            age = os.path.getmtime(lg)
            if age > _best:
                _best = age
                _route = name
except Exception:
    pass
ROUTE = os.path.join(BUILD, _route) if _route else os.path.join(BUILD, "route3")

d = {
    # Which artefact this tick describes.  The clock period is part of
    # the name, because the 17 ns and the 25 ns runs are different
    # designs and confusing them is what made this monitor lie.
    "artefact": "submission (25 ns)",
    "final": os.path.isfile(os.path.join(SUB, "metrics.json")),
    # The live P&R, in the repository's own tree.  Count with ps, NOT
    # `pgrep -f ... | wc -l`: pgrep's pattern matches the shell that is
    # running the pgrep itself, so it counted a phantom process extra.
    "pnr_alive": len(sh("ps -eo cmd | grep 'oxc7/libexec/nextpnr' | grep -v grep").splitlines()),
    "route": _route,
    "fasm": os.path.isfile(os.path.join(ROUTE, "jane.fasm")),
    "bit": os.path.isfile(os.path.join(BUILD, "jane.bit")),
    "router_iter": sh("tail -1 %s/nextpnr.log 2>/dev/null" % ROUTE)[-120:],
}
if d["final"]:
    try:
        m = json.load(open(os.path.join(SUB, "metrics.json")))
        for k, short in (
            ("timing__setup_vio__count__corner:nom_slow_1p08V_125C", "setup_vio_slow"),
            ("timing__hold_vio__count", "hold_vio"),
            ("timing__setup__wns__corner:nom_slow_1p08V_125C", "setup_wns_slow"),
            ("timing__hold__wns__corner:nom_fast_1p32V_m40C", "hold_wns_fast"),
            ("timing__clock__fmax__corner:nom_slow_1p08V_125C", "fmax_slow"),
        ):
            d[short] = m.get(k, "MISSING")
    except Exception as e:
        d["metrics_error"] = str(e)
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
