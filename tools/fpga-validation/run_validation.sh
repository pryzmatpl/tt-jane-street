#!/usr/bin/env bash
# TT-Jane-Street FPGA validation — one reproducible transcript.
#
# Runs on the host that owns the board (piotro, ALINX AX7010 xc7z010clg400-1,
# FT232H JTAG 0403:6014).  Every step keeps its own log in the run dir.
#
#   bash runs/fpga-validation-20261230/run_validation.sh <step>
#
# steps:
#   route6     place & route the synthesised netlist -> build/route6/{jane.fasm,report.json}
#   frames     fasm2frames + xc7frames2bit -> route6/{jane.frames,jane.bit}
#   load       openFPGALoader --detect + load, chain readback
#   simulate   the protocol suite on the RTL (Icarus; in the librelane image)
#
# Tools are the existing oxc7 ones in ~/jtag-work/oxc7/bin; this script only
# sequences them and keeps the log.  Synthesis (step 1) is the repo's
# fpga/build.sh (build/jane.json, build/jane_synth.v already on disk).
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
BUILD="$ROOT/fpga/build"
RUN="$ROOT/runs/fpga-validation-20261230"
OXC7="$HOME/jtag-work/oxc7"
step="${1:-all}"
mkdir -p "$RUN"

do_route() {
  echo "== route6 =="
  mkdir -p "$BUILD/route6"
  ( cd "$OXC7" && ./bin/nextpnr-xilinx \
      --json "$BUILD/jane.json" --top jane_top_x --device xc7z010clg400-1 \
      -o "xdc=$ROOT/fpga/synth/jane.xdc" \
      -o "fasm=$BUILD/route6/jane.fasm" \
      --report "$BUILD/route6/report.json" \
      --freq 50 --threads 4 --placer sa --router router2 \
      --router2-cong-mult 0.25 ) > "$RUN/route6-nextpnr.log" 2>&1
  echo "route_exit=$?"
}

do_frames() {
  echo "== frames/bit =="
  (
    cd "$OXC7" && \
    ./bin/fasm2frames --part xc7z010clg400-1 --db-root "$OXC7/../oxc7-db" \
      "$BUILD/route6/jane.fasm" > "$BUILD/route6/jane.frames" && \
    ./bin/xc7frames2bit --part_name xc7z010clg400-1 \
      --part_file "$OXC7/../oxc7-db/xc7z010clg400-1/part.yaml" \
      --frm_file "$BUILD/route6/jane.frames" \
      --output_file "$BUILD/route6/jane.bit"
  ) > "$RUN/frames.log" 2>&1
  echo "frames_exit=$? bit=$(stat -c %s "$BUILD/route6/jane.bit" 2>/dev/null) bytes"
}

do_load() {
  echo "== load + chain =="
  {
    openFPGALoader -c digilent_hs2 --detect
    openFPGALoader -c digilent_hs2 -b zybo_z7_10 "$BUILD/route6/jane.bit"
  } > "$RUN/load.log" 2>&1
  echo "load_exit=$?"
}

do_simulate() {
  echo "== protocol suite on the RTL (Icarus) =="
  docker run --rm --entrypoint sh \
    -v "$ROOT:/w" -w /w ghcr.io/librelane/librelane:3.1.0rc1 -c '
      iverilog -g2012 -o runs/fpga-validation-20261230/tb_protocol_dump.vvp \
        src/project.sv src/pio.sv test/tb_protocol_dump.v 2>/dev/null || exit 1
      python3 tools/check_protocols_on_rtl.py \
        --vvp-path runs/fpga-validation-20261230/tb_protocol_dump.vvp
    ' > "$RUN/check_protocols_rtl.log" 2>&1
  echo "simulate_exit=$?"
}

case "$step" in
  route6)   do_route ;;
  frames)   do_frames ;;
  load)     do_load ;;
  simulate) do_simulate ;;
  all)      do_route; do_frames; do_load; do_simulate ;;
  *) echo "usage: $0 route6|frames|load|simulate|all" >&2; exit 2 ;;
esac
