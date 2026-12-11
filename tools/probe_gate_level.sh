#!/usr/bin/env bash
# Diagnose the gate-level simulation failure.
#
# The gate-level run fails at the FIRST check -- "the chip resets to a
# known state", which expects uo_out[1] (HOST_RVALID) to be 0 after reset.
# The RTL run passes the same check with the same testbench, so the
# difference is in the netlist or the cell models, not in the design
# intent.
#
# This compiles a tiny probe testbench that instantiates the netlist,
# applies reset, and prints the actual port values. It is a separate
# testbench on purpose: the real one has an $fatal at the end, which stops
# the run before the interesting state can be dumped.
set -uo pipefail

REPO=/home/piotro/.jaisiu/workspace/tt-jane-street
PDK=/home/piotro/.jaisiu/workspace/tt-pdk-ci
RELEASE=/home/piotro/.jaisiu/workspace/release
NETLIST="${1:-$RELEASE/tt_um_jane_street/nl/tt_um_jane_street.nl.v}"

cat > /tmp/gl_probe.v <<'EOF'
// A probe, not a test. It prints what the gate-level netlist actually
// does, so the failure can be read off the values instead of guessed at.
module gl_probe;
  reg clk = 1'b0;
  reg rst_n = 1'b0;
  reg [7:0] ui_in = 8'd0;
  reg [7:0] uio_in = 8'd0;
  wire [7:0] uo_out;
  wire [7:0] uio_out;
  wire [7:0] uio_oe;

  tt_um_jane_street dut (
    .ui_in(ui_in), .uo_out(uo_out), .uio_in(uio_in),
    .uio_out(uio_out), .uio_oe(uio_oe), .ena(1'b1),
    .clk(clk), .rst_n(rst_n)
  );

  always #5 clk = ~clk;

  integer i;
  initial begin
    $display("=== GL PROBE ===");
    // Hold reset for a few cycles, then release it.
    repeat (4) @(posedge clk);
    $display("during reset: uo_out=%b uio_out=%b uio_oe=%b", uo_out, uio_out, uio_oe);
    rst_n = 1'b1;
    repeat (6) @(posedge clk);
    $display("after reset:  uo_out=%b uio_out=%b uio_oe=%b", uo_out, uio_out, uio_oe);
    $display("  uo_out[0] HOST_ACK=%b", uo_out[0]);
    $display("  uo_out[1] HOST_RVALID=%b  (the check that fails)", uo_out[1]);
    // Drive a write strobe and see whether anything responds.
    ui_in = 8'h01;   // HOST_WE high
    repeat (4) @(posedge clk);
    $display("after HOST_WE: uo_out=%b uio_out=%b uio_oe=%b", uo_out, uio_out, uio_oe);
    ui_in = 8'h00;
    repeat (4) @(posedge clk);
    $display("final:         uo_out=%b uio_out=%b uio_oe=%b", uo_out, uio_out, uio_oe);
    $finish;
  end
endmodule
EOF

docker run --rm \
  -v "$REPO:$REPO" \
  -v "$PDK:$PDK" \
  -v "$RELEASE:$RELEASE" \
  -v /tmp/gl_probe.v:/tmp/gl_probe.v \
  --entrypoint bash tt-ci-repro:gatesim \
  -lc '
    set -uo pipefail
    NETLIST="'"$NETLIST"'"
    PDK_ROOT="'"$PDK"'"
    echo "netlist: $NETLIST"
    # Patch the cell models the same way the real gate-level run does.
    rm -rf /tmp/gl-cellmodels && mkdir -p /tmp/gl-cellmodels
    python3 '"$REPO"'/test/patch_cell_models_for_sim.py \
      --in "$PDK_ROOT/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_stdcell.v" \
      --out /tmp/gl-cellmodels/cells.v
    iverilog -g2012 -o /tmp/gl_probe.vvp \
      "$PDK_ROOT/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_udp.v" \
      /tmp/gl-cellmodels/cells.v \
      "$NETLIST" \
      /tmp/gl_probe.v 2>&1 | grep -vE "warning: timing checks" | head -20
    echo "=== compiled, running ==="
    vvp /tmp/gl_probe.vvp
  '
