// Does the IHP UDP flip-flop actually clock?
//
// WHY THIS EXISTS
//
// The gate-level simulation produces x on every output, and the
// diagnostic shows the internal state is x too -- read_active is x
// after reset, when the RTL says 0.
//
// The flip-flop in the netlist is:
//
//   sg13cmos5l_dfrbpq_1 _47095_ (.RESET_B(rst_n),
//                                .D(_00003_),
//                                .Q(read_active),
//                                .CLK(clk));
//
// and the cell model drives it through the UDP primitive:
//
//   not (int_fwire_r, delayed_RESET_B);
//   buf (xcr_0, 0);
//   ihp_dff_r (int_fwire_IQ, power_aware_notifier, delayed_CLK,
//              delayed_D, int_fwire_r, xcr_0);
//
// The UDP table's second column is the notifier `v`, and the patcher
// ties it to 1'b1. The question this testbench answers is whether
// that primitive clocks at all under Icarus, or whether it outputs x
// regardless.
//
// A primitive that never clocks would explain every x in the
// simulation -- and it would be a property of the SIMULATION, not of
// the design.

`default_nettype none

module tb_udp_probe;

  reg clk = 1'b0;
  reg d = 1'b0;
  reg r = 1'b0;
  reg v = 1'b1;
  wire q;

  ihp_dff_r dut (.q(q), .v(v), .clk(clk), .d(d), .r(r), .xcr(1'b0));

  initial begin
    $display("tb_udp_probe: does the IHP UDP flip-flop clock?");

    $display("  before any edge:  q=%b", q);

    // A rising edge with d=1.
    d = 1'b1;
    #5 clk = 1'b1;
    #5 $display("  after posedge, d=1: q=%b", q);

    // A falling edge, then a rising edge with d=0.
    #5 clk = 1'b0;
    d = 1'b0;
    #5 clk = 1'b1;
    #5 $display("  after posedge, d=0: q=%b", q);

    // With the notifier at 0 instead of 1.
    v = 1'b0;
    d = 1'b1;
    #5 clk = 1'b0;
    #5 clk = 1'b1;
    #5 $display("  after posedge, notifier=0: q=%b", q);

    $finish;
  end

endmodule
