// Does the IHP CELL MODEL clock, with the patching applied?
//
// WHY THIS EXISTS
//
// The UDP primitive clocks fine on its own (test/tb_udp_probe.v), and
// the gate-level simulation still produces x on every output. The
// remaining suspect is the CELL MODEL around it -- the wrapper that
// declares the delayed_ signals and the notifier.
//
// This instantiates sg13cmos5l_dfrbpq_1 from the PATCHED model file,
// drives it exactly as the netlist does, and prints the result.
//
// If this works, the problem is in the netlist or the testbench. If it
// does not, the problem is in the cell model or the patching, and
// every x in the gate-level simulation comes from there.

`default_nettype none

module tb_cell_probe;

  reg clk = 1'b0;
  reg d = 1'b0;
  reg rst_n = 1'b0;
  wire q;

  sg13cmos5l_dfrbpq_1 dut (
      .Q(q),
      .CLK(clk),
      .D(d),
      .RESET_B(rst_n)
  );

  initial begin
    $display("tb_cell_probe: does the patched CELL MODEL clock?");

    // Held in reset.
    repeat (4) #5 clk = ~clk;
    #1 $display("  during reset:        q=%b", q);

    rst_n = 1'b1;
    d = 1'b1;
    #5 clk = 1'b1;
    #5 $display("  after posedge, d=1:   q=%b", q);

    #5 clk = 1'b0;
    d = 1'b0;
    #5 clk = 1'b1;
    #5 $display("  after posedge, d=0:   q=%b", q);

    $finish;
  end

endmodule
