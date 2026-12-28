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

# ── THE REBUILD, AND WHETHER THE SHIPPED ARTEFACT IS STILL PRE-FIX ──
#
# On 2026-12-28 a host-bus bug was found by running the protocols on the
# RTL: HR_ENGINE fell through to the PC's offset, and the engine index
# was latched before the ENGINE write was decoded, so a write to ENGINE
# committed against the previous engine.  "Load engine 1's program" put
# it into engine 0.  Fixed in src/pio.sv at 21:43.
#
# The GDS in submission/ was built at 15:06 -- BEFORE the fix.  So a
# tick that reads only submission/metrics.json would say "setup 0,
# hold 0, gates GREEN" and mean it, about a DIFFERENT DESIGN than the
# one in the repository.
#
# That is the same class of lie this monitor was already fixed for
# once (it used to watch the 17 ns baseline).  The numbers are not the
# gate.  The numbers AND the provenance are the gate.  So the probe
# now reports both, and 'submission_stale' is true while the shipped
# metrics predate the RTL.
_rtl = os.path.join(REPO, "src", "pio.sv")
_rtl_m = os.path.getmtime(_rtl) if os.path.isfile(_rtl) else 0
_subm = os.path.join(SUB, "metrics.json")
_sub_m = os.path.getmtime(_subm) if os.path.isfile(_subm) else 0
try:
    _fix = "HR_ENGINE:   wr_offset" in open(_rtl).read()
except Exception:
    _fix = False

# The rebuild: the isolated 25 ns copy, with the fixed RTL, re-running
# the same flow.  It is the only thing that can make submission/ honest.
REBUILD = "/home/piotro/.jaisiu/flow-reruns/t25ns/runs/wokwi"
_steps = []
try:
    _steps = sorted(n for n in os.listdir(REBUILD) if n[0].isdigit())
except Exception:
    pass
_rebuilt = os.path.isfile(os.path.join(REBUILD, "final", "metrics.json"))

d["rtl_fix_present"] = _fix
d["submission_mtime"] = (_sub_m and __import__("datetime").datetime.utcfromtimestamp(_sub_m).strftime("%Y-%m-%dT%H:%M:%SZ")) or None
d["rtl_mtime"] = (_rtl_m and __import__("datetime").datetime.utcfromtimestamp(_rtl_m).strftime("%Y-%m-%dT%H:%M:%SZ")) or None
# TRUE means: the shipped metrics describe a netlist built BEFORE the
# fix.  While it is true the timing gates say nothing about the chip in
# the repository, and no submission claim may be made.
d["submission_stale"] = bool(_fix and _sub_m and _rtl_m and _sub_m < _rtl_m)
d["rebuild_step"] = _steps[-1] if _steps else None
d["rebuild_steps"] = len(_steps)
d["rebuild_final"] = _rebuilt
d["rebuild_alive"] = len(sh("ps -eo cmd | grep run_ci_like_runner | grep -v grep").splitlines())
if _rebuilt:
    try:
        _rm = json.load(open(os.path.join(REBUILD, "final", "metrics.json")))
        d["rebuild_setup_vio_slow"] = _rm.get("timing__setup_vio__count__corner:nom_slow_1p08V_125C", "MISSING")
        d["rebuild_hold_vio"] = _rm.get("timing__hold_vio__count", "MISSING")
        d["rebuild_drc"] = _rm.get("route__drc_errors", "MISSING")
    except Exception as e:
        d["rebuild_metrics_error"] = str(e)

# ── THE GITHUB CI ────────────────────────────────────────────────
#
# The reconciler watched the ASIC flow and the FPGA build, and nothing
# watched the CI -- so the test job went red at 22:27 on a push and
# nobody saw it until the operator pasted the run URL.
#
# The host has a GitHub credential in its git credential store, which is
# what tools/check_ci_authed.sh uses.  The unauthenticated API is rate
# limited (60/hour) and this session burns them, so use the credential.
#
# Only the LATEST run of the `test` workflow is reported.  The `gds`
# workflow is cancelled at the 6 h wall by design (the competition
# allows a local flow via custom_gds), so a cancelled gds job is NOT a
# failure and is not reported as one.
try:
    import urllib.request
    _tok = sh("printf 'protocol=https\\nhost=github.com\\n\\n' | git credential fill 2>/dev/null | grep '^password=' | cut -d= -f2").strip()
    if _tok:
        _req = urllib.request.Request(
            "https://api.github.com/repos/pryzmatpl/tt-jane-street/actions/workflows/test.yaml/runs?per_page=1",
            headers={"Authorization": "token " + _tok, "Accept": "application/vnd.github+json"})
        _d = json.load(urllib.request.urlopen(_req, timeout=20))
        _runs = _d.get("workflow_runs") or []
        if _runs:
            _r = _runs[0]
            d["ci_test_status"] = _r.get("status")
            d["ci_test_conclusion"] = _r.get("conclusion")
            d["ci_test_head"] = (_r.get("head_sha") or "")[:7]
            d["ci_test_run"] = _r.get("id")
        else:
            d["ci_test_status"] = "no runs"
    else:
        d["ci_test_status"] = "no credential"
except Exception as e:
    d["ci_test_error"] = str(e)[:200]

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
