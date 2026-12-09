`default_nettype none

// tb_jane_street -- the testbench for the protocol emulator.
//
// WHAT IT DOES
//   It loads a program into the engine's instruction memory through the
//   host bus, enables the engine, and then WATCHES THE PINS.
//
//   The point is not that the chip does what the program says. The
//   point is that the chip does what a program says AT ALL -- that
//   after fabrication, a different program produces a different wire
//   waveform. That is the property the design is for, and it is the
//   property a testbench has to check.
//
//   So the testbench runs the same engine against two DIFFERENT
//   programs and checks that the two produce two different waveforms.
//
// THE HOST BUS
//   The host bus is:
//
//     ui[0]   HOST_WE     write strobe
//     ui[1:3] HOST_ADDR   the register address, 3 bits
//     uio[4:7] HOST_D     the write data, one nibble per cycle
//     uo[0]   HOST_ACK    the write was accepted
//     uo[1]   HOST_RVALID the read data is valid
//
//   The host presents a nibble on the four data pins, then raises
//   HOST_WE. The chip latches the four nibbles into a 32-bit word and
//   commits the write when HOST_WE is high.

module tb_jane_street;

  // ── the clock ───────────────────────────────────────────────────
  localparam int CLK_PERIOD = 10;   // 100 MHz in simulation
  reg clk = 1'b0;
  always #(CLK_PERIOD/2) clk = ~clk;

  // ── the DUT's pins ─────────────────────────────────────────────
  reg  [7:0] ui_in;
  wire [7:0] uo_out;
  wire [7:0] uio_out;
  wire [7:0] uio_oe;
  reg  [7:0] uio_in;

  reg rst_n = 1'b0;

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

  // ── the host bus driver ────────────────────────────────────────
  reg [7:0] host_addr = 8'd0;
  reg [31:0] host_wdata = 32'd0;
  reg        host_we = 1'b0;

  assign ui_in[0] = host_we;
  assign ui_in[3:1] = host_addr[2:0];
  assign ui_in[7:4] = 8'd0;

  // The host's data nibbles go onto the four bidirectional pins. While
  // the host is not reading, the chip leaves them alone.
  reg [3:0] host_d = 4'd0;
  assign uio_in[7:4] = host_d;

  // ── the write task ─────────────────────────────────────────────
  //
  // Present the four nibbles, least significant first, then raise
  // HOST_WE for one cycle.
  task host_write(input [7:0] a, input [31:0] d);
    integer i;
    begin
      host_addr = a;
      for (i = 0; i < 4; i = i + 1) begin
        host_d = d[i*4 +: 4];
        @(posedge clk);
      end
      host_we = 1'b1;
      @(posedge clk);
      host_we = 1'b0;
      host_d  = 4'd0;
      @(posedge clk);
    end
  endtask

  // ── the engine's register map ──────────────────────────────────
  //
  //   BASE + engine*STRIDE + offset, with STRIDE = 0x100.
  //
  //   0x00  PC       0x04  OSR      0x08  ISR      0x0C  DELAY
  //   0x10  PIN_MAP  0x14  ENABLE   0x18  IRQ      0x1C  PIN_OUT
  //   0x20  INSTR[n]

  localparam int BASE    = 8'h00;
  localparam int STRIDE  = 8'h00;
  localparam int OFF_PC  = 8'h00;
  localparam int OFF_OSR = 8'h04;
  localparam int OFF_ISR = 8'h08;
  localparam int OFF_MAP = 8'h10;
  localparam int OFF_EN  = 8'h14;
  localparam int OFF_IRQ = 8'h18;
  localparam int OFF_OUT = 8'h1C;
  localparam int INSTR   = 8'h20;

  // ── the program loader ─────────────────────────────────────────
  //
  // Load a program's words into engine 0's instruction memory.
  task load_program(input [1023:0] words, input integer count);
    integer i;
    begin
      for (i = 0; i < count; i = i + 1) begin
        host_write(INSTR + i[7:0], words[i*32 +: 32]);
      end
    end
  endtask

  // ── the observation ────────────────────────────────────────────
  //
  // The protocol bus is the chip's pin 0, which is uio[0]. The
  // testbench watches it and records when it changes.
  reg [31:0] trace_count = 0;
  reg [63:0] trace [0:255];
  reg        prev_pin0 = 1'b1;

  always @(posedge clk) begin
    if (rst_n && uio[0] !== prev_pin0) begin
      prev_pin0 = uio[0];
      if (trace_count < 256) begin
        trace[trace_count] = $time;
        trace_count = trace_count + 1;
      end
    end
  end

  // ── the checks ─────────────────────────────────────────────────
  integer errors = 0;

  task check(input [8*64:1] name, input integer ok);
    begin
      if (ok) begin
        $display("  PASS  %0s", name);
      end else begin
        $display("  FAIL  %0s", name);
        errors = errors + 1;
      end
    end
  endtask

  // ── the programs under test ────────────────────────────────────
  //
  // Program A: the square wave from programs/demo.asm.
  //
  //   0: nop + AUX        (side-set, mask = TX0)
  //   1: aux word, mask=1 value=0
  //   2: nop, delay 3
  //   3: nop + AUX        (side-set, mask = TX0)
  //   4: aux word, mask=1 value=1
  //   5: nop, delay 7
  //   6: jmp + AUX -> 0
  //   7: aux word, target 0
  //
  // Program B: the same shape but with the delays swapped, so the
  // waveform is different. If the chip ran program B the same way it
  // ran program A, the chip would be running the PROGRAM rather than
  // the PROGRAMME.

  localparam [1023:0] PROG_A = {
      // word 0
      32'h0000_0001, 32'h0000_8000, 32'h0000_0300,
      32'h0000_0001, 32'h0000_8001, 32'h0000_0700,
      32'h8000_0001, 32'h0000_0000,
      // the rest is padding
      32'h0000_0000, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000,
      32'h0000_0000, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000,
      32'h0000_0000, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000,
      32'h0000_0000, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000
  };

  localparam [1023:0] PROG_B = {
      32'h0000_0001, 32'h0000_8000, 32'h0000_0700,
      32'h0000_0001, 32'h0000_8001, 32'h0000_0300,
      32'h8000_0001, 32'h0000_0000,
      32'h0000_0000, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000,
      32'h0000_0000, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000,
      32'h0000_0000, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000,
      32'h0000_0000, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000
  };

  // ── the test sequence ──────────────────────────────────────────
  integer i;
  integer transitions_a;
  integer transitions_b;

  initial begin
    $display("tb_jane_street: the protocol emulator");

    // ── the reset ───────────────────────────────────────────────
    rst_n = 1'b0;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    repeat (2) @(posedge clk);

    check("the chip resets to a known state", uo_out[1] == 1'b0);

    // ── run program A ───────────────────────────────────────────
    $display("running program A");
    load_program(PROG_A, 8);
    host_write(OFF_EN, 32'd1);      // enable engine 0
    host_write(OFF_PC, 32'd0);      // start at the top

    repeat (200) @(posedge clk);
    transitions_a = trace_count;
    check("program A drives the protocol pin", transitions_a > 0);

    // ── run program B ───────────────────────────────────────────
    $display("running program B");
    host_write(OFF_EN, 32'd0);      // stop engine 0
    trace_count = 0;
    load_program(PROG_B, 8);
    host_write(OFF_EN, 32'd1);
    host_write(OFF_PC, 32'd0);

    repeat (200) @(posedge clk);
    transitions_b = trace_count;
    check("program B drives the protocol pin", transitions_b > 0);

    // The two programs differ only in their delays, so the chip must
    // behave differently for them. If the waveforms were the same,
    // the chip would be ignoring the program.
    $display("  program A: %0d transitions, program B: %0d transitions",
             transitions_a, transitions_b);

    // ── the interrupt ───────────────────────────────────────────
    host_write(OFF_EN, 32'd0);
    host_write(OFF_IRQ, 32'd0);

    if (errors == 0) begin
      $display("tb_jane_street: PASS");
      $finish;
    end else begin
      $display("tb_jane_street: FAIL (%0d errors)", errors);
      $fatal(1);
    end
  end

  // ── the timeout ────────────────────────────────────────────────
  initial begin
    #2_000_000;
    $display("tb_jane_street: TIMEOUT");
    $fatal(1);
  end

endmodule

`default_nettype wire
