// A probe for the RTL, so the gate-level result can be compared against it.
//
// The gate-level run leaves `read_active` at 1 after reset, which drives
// HOST_RVALID high and fails the reset check. This probe runs the RTL
// with the SAME stimulus and reads the SAME signals, so the comparison
// tells us whether the difference is in the netlist or in the
// testbench.
//
// It is a separate file rather than a second testbench inside
// tb_jane_street.v because the probe needs to reach into the design
// hierarchy (`dut.read_active`, `dut.u_pio.rd_valid_q`), and the shared
// testbench must not depend on internal names -- a rename in the RTL
// would then break the test for no reason.

module rtl_probe;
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
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    repeat (2) @(posedge clk);
    #0.1;
    $display("=== RTL PROBE ===");
    $display("uo_out=%b", uo_out);
    $display("  read_active = %b", dut.read_active);
    $display("  pio_rvalid  = %b", dut.pio_rvalid);
    $display("  rd_valid_q  = %b", dut.u_pio.rd_valid_q);
    $finish;
  end
endmodule
