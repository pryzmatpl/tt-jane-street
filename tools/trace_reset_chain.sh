#!/usr/bin/env bash
# Trace the reset chain inside the gate-level netlist.
#
# The reset reaches the flip-flops through a long chain of buffers:
#
#     rst_n -> net22328 -> ... -> net21853 -> net21848 -> net21847 -> RESET_B
#
# and the gate-level run leaves uo_out[1] (HOST_RVALID) at 1 after reset,
# which means the reset is not arriving. This probe prints the value of
# every net in that chain, so the break is located rather than guessed at.
set -uo pipefail

REPO=/home/piotro/.jaisiu/workspace/tt-jane-street
PDK=/home/piotro/.jaisiu/workspace/tt-pdk-ci
RELEASE=/home/piotro/.jaisiu/workspace/release
NETLIST="${1:-$RELEASE/tt_um_jane_street/nl/tt_um_jane_street.nl.v}"

cat > /tmp/gl_rst_trace.v <<'EOF'
// Locate where the reset chain breaks.
module gl_rst_trace;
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

  initial begin
    $display("=== RESET CHAIN ===");
    #1;
    $display("t=1   rst_n=%b net22328=%b net21853=%b net21848=%b net21847=%b",
             rst_n, dut.net22328, dut.net21853, dut.net21848, dut.net21847);
    $display("     read_active=%b pio_rvalid=%b", dut.read_active, dut.pio_rvalid);
    repeat (3) @(posedge clk);
    $display("clk   rst_n=%b net22328=%b net21853=%b net21848=%b net21847=%b",
             rst_n, dut.net22328, dut.net21853, dut.net21848, dut.net21847);
    $display("     read_active=%b pio_rvalid=%b", dut.read_active, dut.pio_rvalid);
    rst_n = 1'b1;
    #1;
    $display("rel   rst_n=%b net22328=%b net21853=%b net21848=%b net21847=%b",
             rst_n, dut.net22328, dut.net21853, dut.net21848, dut.net21847);
    repeat (4) @(posedge clk);
    #0.1;
    $display("after rst_n=%b net22328=%b net21853=%b net21848=%b net21847=%b",
             rst_n, dut.net22328, dut.net21853, dut.net21848, dut.net21847);
    $display("uo_out=%b pio_rvalid=%b", uo_out, dut.pio_rvalid);
    $display("clock chain: clk=%b clknet_8_95_0_clk=%b clknet_leaf_264_clk=%b",
             clk, dut.clknet_8_95_0_clk, dut.clknet_leaf_264_clk);
    $display("pio_rvalid ff: RESET_B=%b CLK=%b",
             dut.net21847, dut.clknet_leaf_264_clk);
    $display("--- after the testbench's exact reset sequence ---");
    $display("uo_out=%b  pio_rvalid=%b  read_active=%b", uo_out, dut.pio_rvalid, dut.read_active);
    $display("  read_active ff RESET_B=net21848=%b CLK=%b",
             dut.net21848, dut.clknet_leaf_264_clk);
    $display("  pio_rvalid  ff RESET_B=net21847=%b", dut.net21847);
    $display("--- after a further settle ---");
    #0.1;
    $display("uo_out=%b  pio_rvalid=%b", uo_out, dut.pio_rvalid);
    $display("clock chain walk:");
    $display("  clk                  = %b", clk);
    $display("  clknet_0_clk         = %b", dut.clknet_0_clk);
    $display("  clknet_2_2_0_clk     = %b", dut.clknet_2_2_0_clk);
    $display("  clknet_4_5_0_clk     = %b", dut.clknet_4_5_0_clk);
    $display("  clknet_8_95_0_clk    = %b", dut.clknet_8_95_0_clk);
    $display("  clknet_leaf_264_clk  = %b", dut.clknet_leaf_264_clk);
    $finish;
  end
endmodule
EOF

docker run --rm \
  -v "$REPO:$REPO" \
  -v "$PDK:$PDK" \
  -v "$RELEASE:$RELEASE" \
  -v /tmp/gl_rst_trace.v:/tmp/gl_rst_trace.v \
  --entrypoint bash tt-ci-repro:gatesim \
  -lc '
    set -uo pipefail
    NETLIST="'"$NETLIST"'"
    PDK_ROOT="'"$PDK"'"
    rm -rf /tmp/gl-cellmodels && mkdir -p /tmp/gl-cellmodels
    python3 '"$REPO"'/test/patch_cell_models_for_sim.py \
      --in "$PDK_ROOT/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_stdcell.v" \
      --out /tmp/gl-cellmodels/cells.v
    iverilog -g2012 -o /tmp/gl_rst_trace.vvp \
      "$PDK_ROOT/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_udp.v" \
      /tmp/gl-cellmodels/cells.v \
      "$NETLIST" \
      /tmp/gl_rst_trace.v 2>&1 | grep -vE "warning: timing checks" | head -10
    echo "=== running ==="
    vvp /tmp/gl_rst_trace.vvp
  '
