// A diagnostic testbench for the gate-level simulation.
//
// WHY THIS EXISTS
//
// The gate-level simulation FAILS: the post-synthesis netlist and the
// RTL disagree, and the difference has to be found rather than
// described. docs/VERIFICATION.md records the finding -- read_active
// is 1 in the netlist after reset, which drives HOST_RVALID
// (uo_out[1]) high -- and this testbench is the instrument for
// narrowing it down.
//
// It drives the SAME stimulus as tb_jane_street.v and prints the
// chip's state after every step, so the two levels can be compared
// line by line.
//
// It is a separate file rather than a flag on the main testbench,
// because the main testbench is also the RTL testbench and must stay
// exactly what the CI runs.

`default_nettype none

module tb_gl_diag;

  localparam int CLK_PERIOD = 10;
  reg clk = 1'b0;
  always #(CLK_PERIOD/2) clk = ~clk;

  reg  [7:0] ui_in;
  wire [7:0] uo_out;
  wire [7:0] uio_out;
  wire [7:0] uio_oe;

  reg rst_n = 1'b0;

  reg [3:0] host_addr = 4'd0;
  reg [31:0] host_wdata = 32'd0;
  reg        host_we = 1'b0;
  reg [3:0] host_d = 4'd0;
  reg       host_dvalid = 1'b0;
  wire [7:0] uio_in = {host_d, 4'd0};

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

  assign ui_in[0] = host_we;
  assign ui_in[3:1] = host_addr[2:0];
  assign ui_in[4] = host_addr[3];
  assign ui_in[7] = host_dvalid;
  assign ui_in[6:5] = 2'd0;

  // The window registers.
  localparam int W_ENABLE   = 3;
  localparam int W_PC       = 0;
  localparam int W_INSTR_A  = 9;
  localparam int W_INSTR_D  = 10;

  localparam real SETTLE = 0.1;

  task host_write(input [3:0] addr, input [31:0] data);
    begin
      host_addr = addr;
      // The payload goes out in four nibbles, least significant first.
      host_d = data[3:0];   host_dvalid = 1'b1; host_we = 1'b0; #(CLK_PERIOD);
      host_d = data[7:4];   host_dvalid = 1'b1; host_we = 1'b0; #(CLK_PERIOD);
      host_d = data[11:8];  host_dvalid = 1'b1; host_we = 1'b0; #(CLK_PERIOD);
      host_d = data[15:12]; host_dvalid = 1'b1; host_we = 1'b0; #(CLK_PERIOD);
      // Then the write strobe, with the data pins zeroed.
      host_d = 4'd0; host_dvalid = 1'b0; host_we = 1'b1; #(CLK_PERIOD);
      host_we = 1'b0; host_dvalid = 1'b0; #(CLK_PERIOD);
    end
  endtask

  task dump_state(input [8*32:1] label);
    begin
      #(SETTLE);
      $display("  %0s  uo_out=%b  uio_out=%b  uio_oe=%b",
               label, uo_out, uio_out, uio_oe);
      // The internal state is probed by its NETLIST name, not by its
      // RTL name: after synthesis the signals are flattened and
      // escaped, so dut.read_nibble does not exist. The names are
      // the ones in the netlist, with the backslash escape.
      $display("      read_active=%b  read_nibble=%b%b%b  read_shift[0]=%b",
               dut.\read_active ,
               dut.\read_nibble[2] , dut.\read_nibble[1] , dut.\read_nibble[0] ,
               dut.\read_shift[0] );
    end
  endtask

  initial begin
    $display("tb_gl_diag: the gate-level diagnostic");

    rst_n = 1'b0;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    repeat (2) @(posedge clk);
    dump_state("after reset      ");

    // A single write, to see whether the host bus works at all.
    host_write(W_ENABLE, 32'd1);
    dump_state("after ENABLE=1   ");

    host_write(W_ENABLE, 32'd0);
    dump_state("after ENABLE=0   ");

    $finish;
  end

endmodule
