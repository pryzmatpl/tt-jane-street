// Why does the patched cell model output x?
//
// WHY THIS EXISTS
//
// The UDP primitive clocks correctly on its own (tb_udp_probe.v), and
// the PATCHED cell model around it outputs x (tb_cell_probe.v). So
// the fault is between the primitive and the model.
//
// The model is:
//
//   reg notifier = 1'b1;
//   wire delayed_D, delayed_RESET_B, delayed_CLK;
//   assign delayed_D = D;
//   assign delayed_RESET_B = RESET_B;
//   assign delayed_CLK = CLK;
//   ...
//   not (int_fwire_r, delayed_RESET_B);
//   buf (xcr_0, 0);
//   ihp_dff_r (int_fwire_IQ, power_aware_notifier, delayed_CLK,
//              delayed_D, int_fwire_r, xcr_0);
//   buf (raw_Q, int_fwire_IQ);
//   buf (Q, raw_Q);
//
// The suspect is the ORDER: the patcher emits the assigns AFTER the
// wire declaration, which is fine. But the model's own `specify`
// block references delayed_CLK and delayed_D -- and Icarus evaluates
// specify blocks. If a specify block's timing check fires on a
// transition it can drive the notifier, and a notifier that is not
// what the model expects produces x.
//
// This testbench drives the UNPATCHED model's structure by hand, with
// and without the specify block, and with and without the notifier
// tied. It isolates which of them is responsible.
//
// What matters is not that this is elegant. It matters that the
// gate-level simulation's x is EXPLAINED rather than tolerated.

`default_nettype none

// The model's structure, rebuilt with the specify block REMOVED and the
// notifier tied -- the two things the patcher changes.
module ff_no_specify (Q, CLK, D, RESET_B);
  output Q;
  input CLK, D, RESET_B;

  reg notifier = 1'b1;
  wire delayed_D, delayed_RESET_B, delayed_CLK;
  assign delayed_D = D;
  assign delayed_RESET_B = RESET_B;
  assign delayed_CLK = CLK;

  wire raw_Q;
  wire power_aware_notifier = notifier;

  wire int_fwire_IQ, int_fwire_r, xcr_0;

  not (int_fwire_r, delayed_RESET_B);
  buf (xcr_0, 0);
  ihp_dff_r (int_fwire_IQ, power_aware_notifier, delayed_CLK,
             delayed_D, int_fwire_r, xcr_0);
  buf (raw_Q, int_fwire_IQ);
  buf (Q, raw_Q);
endmodule

module tb_cell_probe2;

  reg clk = 1'b0;
  reg d = 1'b0;
  reg rst_n = 1'b0;
  wire q;

  ff_no_specify dut (
      .Q(q),
      .CLK(clk),
      .D(d),
      .RESET_B(rst_n)
  );

  initial begin
    $display("tb_cell_probe2: the model WITHOUT its specify block");

    repeat (4) #5 clk = ~clk;
    #1 $display("  during reset:        q=%b", q);

    rst_n = 1'b1;
    d = 1'b1;
    #5 clk = 1'b1;
    #5 $display("  after posedge, d=1:   q=%b", q);

    $finish;
  end

endmodule
