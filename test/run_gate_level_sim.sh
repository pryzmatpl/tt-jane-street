#!/usr/bin/env bash
# Gate-level simulation for the Jane Street protocol emulator.
#
# WHAT THIS IS
#
# The competition says gate-level simulation is "strongly recommended", and
# docs/VERIFICATION.md says plainly: "There is no gate-level simulation. The
# Tiny Tapeout flow recommends it, and it would catch the timing bugs that
# RTL simulation cannot. The design has not been through it."
#
# So this is that simulation. It runs the POST-SYNTHESIS NETLIST -- the
# gate-level database the flow actually produced -- against the PDK's
# standard-cell models, with the SAME testbench the RTL test uses.
#
# The point is not to re-test the architecture. The RTL test already does
# that. The point is to test the thing the RTL test CANNOT see: the netlist
# that will be fabricated. A gate-level sim catches the bugs that only exist
# after synthesis -- a mis-mapped cell, a tie that synthesis tied differently
# than the RTL intended, a cell that behaves differently from the RTL it
# replaced.
#
# WHAT IT NEEDS
#
#   the flat netlist     runs/wokwi/.../tt_um_jane_street.nl.v
#                         (or the released release/tt_um_jane_street/nl/)
#   the cell models      $PDK_ROOT/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_stdcell.v
#   the primitives       .../sg13cmos5l_udp.v
#   the testbench        test/tb_jane_street.v, unmodified
#
# The testbench is REUSED rather than rewritten, and that is the point: the
# gate-level run must check the same property as the RTL run, or a pass at
# one level says nothing about the other. The only thing that changes is
# WHICH implementation of tt_um_jane_street gets linked.
#
# WHY IT IS A SEPARATE SCRIPT
#
# Because it needs artefacts that only exist after a flow run. The RTL
# test needs nothing but the source, so it runs everywhere, including in CI
# with no PDK. This one needs the netlist and the PDK, so it is a separate
# target that SKIPS (rather than fails) when they are absent. A test that
# cannot run must say so; it must not pass silently.
#
# THE CELL MODELS ARE PATCHED, AND THE PDK IS NOT MODIFIED
#
# The IHP cell models route every signal through a "delayed" copy that the
# specify block's timing checks are supposed to drive. Icarus does not
# implement those, so the copies are undriven wires -- which are `x` -- and
# an `x` on the delayed clock means the flip-flops never clock at all.
# See test/patch_cell_models_for_sim.py for the full mechanism. The models
# are copied to a scratch directory and patched THERE; the PDK on disk is
# untouched.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

IVERILOG="${IVERILOG:-iverilog}"
VVP="${VVP:-vvp}"
PYTHON="${PYTHON:-python3}"

# The PDK root: the environment first, then the usual places.
PDK_ROOT="${PDK_ROOT:-}"
if [ -z "$PDK_ROOT" ]; then
  for c in /home/node/.jaisiu/workspace/tt-pdk-ci \
           /home/piotro/.jaisiu/workspace/tt-pdk-ci \
           "$HOME/.jaisiu/workspace/tt-pdk-ci"; do
    if [ -d "$c/ihp-sg13cmos5l" ]; then PDK_ROOT="$c"; break; fi
  done
fi

# The netlist: prefer the one the CURRENT flow run produced, and fall back
# to the released one. A released netlist is a valid thing to simulate; it
# is just not the newest thing. GL_NETLIST overrides both.
NETLIST="${GL_NETLIST:-}"
for c in \
  "runs/wokwi/45-openroad-detailedrouting/tt_um_jane_street.nl.v" \
  "runs/wokwi/13-openroad-floorplan/tt_um_jane_street.nl.v" \
  "release/tt_um_jane_street/nl/tt_um_jane_street.nl.v" \
  "/home/node/.jaisiu/workspace/release/tt_um_jane_street/nl/tt_um_jane_street.nl.v" \
  "/home/piotro/.jaisiu/workspace/release/tt_um_jane_street/nl/tt_um_jane_street.nl.v"
do
  if [ -z "$NETLIST" ] && [ -f "$c" ]; then NETLIST="$c"; break; fi
done

CELLMODELS=""
if [ -n "$PDK_ROOT" ] && [ -f "$PDK_ROOT/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_stdcell.v" ]; then
  CELLMODELS="$PDK_ROOT/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_stdcell.v"
fi

# The UDP file. The standard-cell models instantiate PRIMITIVES -- ihp_dff_r,
# ihp_mux2, ihp_latch and so on -- and those primitives are defined in a
# separate file. Without it, elaboration fails with ~16,000 "Unknown module
# type" errors, one per primitive instance.
UDP=""
if [ -n "$PDK_ROOT" ] && [ -f "$PDK_ROOT/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_udp.v" ]; then
  UDP="$PDK_ROOT/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_udp.v"
fi

echo "=== gate-level simulation ==="
echo "netlist:     ${NETLIST:-<none found>}"
echo "cell models: ${CELLMODELS:-<none found>}"
echo "primitives:  ${UDP:-<none found>}"
echo "testbench:   test/tb_jane_street.v"

if ! command -v "$IVERILOG" >/dev/null 2>&1; then
  echo "SKIP  no $IVERILOG on this machine"
  exit 0
fi
if [ -z "$NETLIST" ]; then
  echo "SKIP  no gate-level netlist (run the flow first)"
  exit 0
fi
if [ -z "$CELLMODELS" ]; then
  echo "SKIP  no PDK cell models (set PDK_ROOT)"
  exit 0
fi
if [ -z "$UDP" ]; then
  echo "SKIP  no PDK primitive models (set PDK_ROOT)"
  exit 0
fi

OUT=/tmp/tb_jane_street_gl.vvp
echo "=== patching the cell models ==="
PATCHED=/tmp/gl-cellmodels
rm -rf "$PATCHED"
mkdir -p "$PATCHED"

# The patcher is a SCRIPT, not a sed, because the declarations list several
# signals on one line in varying combinations:
#
#     wire delayed_D, delayed_RESET_B, delayed_CLK;
#     wire delayed_D, delayed_SCD, delayed_SCE, delayed_RESET_B, delayed_CLK;
#
# and each name has to be tied to its own undelayed source. The patcher
# FAILS LOUDLY if it matches nothing, so a change in the cell models cannot
# silently turn this into a no-op -- which would look like a passing
# simulation of a design that was never actually simulated.
if ! "$PYTHON" "$ROOT/test/patch_cell_models_for_sim.py" \
      --in "$CELLMODELS" --out "$PATCHED/cells.v"; then
  echo "FAIL  could not patch the cell models"
  exit 1
fi

echo "=== compiling ==="
# The primitives first, then the patched cell models, then the netlist, then
# the testbench. The testbench instantiates tt_um_jane_street, which the
# netlist provides.
if ! "$IVERILOG" -g2012 -o "$OUT" \
      "$UDP" \
      "$PATCHED/cells.v" \
      "$NETLIST" \
      "$ROOT/test/tb_jane_street.v" 2>&1 | tee /tmp/gl-compile.log; then
  echo "FAIL  compile failed"
  exit 1
fi
if [ -s /tmp/gl-compile.log ]; then
  echo "NOTE  the compiler printed the above"
fi

echo "=== running ==="
"$VVP" "$OUT" 2>&1 | tee /tmp/gl-run.log
RC=${PIPESTATUS[0]}
echo "=== GATE-LEVEL SIM EXIT: $RC ==="
exit "$RC"
