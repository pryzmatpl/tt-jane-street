// A minimal top-level for the cocotb test.
//
// The cocotb test drives the chip itself -- it loads a program through
// the host bus and watches the pins -- so it needs the chip as the
// top-level module, not the plain-Verilog testbench. The two cannot
// share a simulation: the Verilog testbench calls $finish when it is
// done, which shuts the simulator down in the middle of the cocotb
// run.
//
// The input pins are REGs, not constants, because cocotb drives them:
// the host bus is how the test loads a program, and the protocol pins
// are what it watches.

`timescale 1ns/1ps

module tt_um_jane_street_cocotb;

  reg clk = 1'b0;

  // The reset STARTS HIGH and cocotb pulses it LOW.
  //
  // The chip's flops are reset by the NEGEDGE of rst_n. If rst_n
  // starts low there is never a negedge, so the chip's registers are
  // never reset and stay X -- which is exactly what the cocotb test
  // saw.
  reg rst_n = 1'b1;

  // The clock. cocotb drives rst_n itself.
  always #5 clk = ~clk;

  // The chip's input pins. cocotb drives these.
  //
  // They start at ZERO, not X. cocotb only writes them during a
  // host transfer, and the chip samples them every cycle: an X on the
  // data bus would land in the nibble history and corrupt the next
  // transfer's payload.
  reg  [7:0] ui_in  = 8'd0;
  reg  [7:0] uio_in = 8'd0;

  wire [7:0] uo_out;
  wire [7:0] uio_out;
  wire [7:0] uio_oe;

  tt_um_jane_street dut (
      .ui_in  (ui_in),
      .uo_out (uo_out),
      .uio_in (uio_in),
      .uio_out(uio_out),
      .uio_oe (uio_oe),
      .ena    (1'b1),
      .clk    (clk),
      .rst_n  (rst_n)
  );

endmodule
