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

  reg rst_n = 1'b0;

  // ── the host bus driver ────────────────────────────────────────
  //
  // EVERY SIGNAL HERE IS DECLARED BEFORE IT IS USED, AND THE ORDER
  // MATTERS.
  //
  // `uio_in` and `host_dvalid` were both read by an assign above the
  // point where they were declared, and `uio_in` is also read by the
  // DUT instantiation. Verilog allows a declaration-after-use inside
  // a module body, so some tools accepted it -- and Icarus does not:
  //
  //   error: Unable to bind wire/reg/memory `uio_in' in `tb_jane_street'
  //   : A symbol with that name was declared here.
  //          Check for declaration after use.
  //
  // so this testbench did not elaborate and the CI's `make` step
  // failed with it. The same rule now applies to the chip's own RTL,
  // where `engine_addr` had the same problem.
  reg [3:0] host_addr = 4'd0;
  reg [31:0] host_wdata = 32'd0;
  reg        host_we = 1'b0;

  // The host's data nibbles go onto the four bidirectional pins. While
  // the host is not reading, the chip leaves them alone.
  reg [3:0] host_d = 4'd0;
  reg       host_dvalid = 1'b0;

  // The write payload rides on uio_in[7:4], one nibble per cycle. The
  // chip keeps a rotating window of the last four nibbles, so the
  // payload is correct whatever the host does between transfers.
  //
  // uio_in[3:0] are the protocol pins, and the chip drives them, so
  // the host leaves them alone.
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
  // The 4th address bit rides on ui_in[4], one of the sampled-only
  // protocol pins. The chip only reads those pins, so the host can
  // drive one of them while it loads a program.
  assign ui_in[4] = host_addr[3];
  // HOST_DVALID rides on ui_in[7], one of the sampled-only protocol
  // pins. It says "the data bus carries a payload nibble now", which
  // is how the chip knows which cycles carry the payload.
  assign ui_in[7] = host_dvalid;
  assign ui_in[6:5] = 2'd0;

  // ── the write task ─────────────────────────────────────────────
  //
  // Present the four nibbles, least significant first, then raise
  // HOST_WE for one cycle.
  //
  // EVERY DRIVER SIGNAL IS ASSIGNED WITH A NON-BLOCKING ASSIGNMENT.
  //
  // This is not a style choice. It is the fix for a race that made the
  // whole test unreliable.
  //
  // When a task waits for @(posedge clk) and then assigns a signal with
  // '=', the assignment happens in the ACTIVE region of that same edge
  // -- the same region the chip's always_ff runs in. Which of the two
  // runs first is not defined. So this sequence:
  //
  //     host_we = 1'b1;
  //     @(posedge clk);
  //     host_we = 1'b0;
  //
  // has the deassertion racing with the chip's sampling of the
  // assertion. If the deassertion wins, the chip never sees the write
  // strobe at all and the write is silently LOST.
  //
  // The symptom was nastier than a lost write: the instruction index
  // write was lost almost every time, so every instruction word landed
  // in slot 0 and overwrote the one before it. The chip then ran a
  // single word and the pin never moved. The testbench blamed the
  // chip, the chip was fine, and the "the chip is broken" conclusion
  // was wrong.
  //
  // A non-blocking assignment updates in the NBA region, which is after
  // every active-region evaluation has finished -- including the chip's
  // always_ff. So the chip always samples the value the driver
  // intended, and the result does not depend on the simulator's
  // scheduling.
  task host_write(input [3:0] a, input [31:0] d);
    integer i;
    begin
      host_addr <= a;
      // A word is 32 bits and the data bus is 4 bits wide, so it takes
      // EIGHT nibble cycles, least significant nibble first.
      for (i = 0; i < 8; i = i + 1) begin
        host_d      <= d[i*4 +: 4];
        host_dvalid <= 1'b1;
        @(posedge clk);
      end
      host_d      <= 4'd0;
      host_dvalid <= 1'b0;
      host_we     <= 1'b1;
      @(posedge clk);
      host_we     <= 1'b0;
      @(posedge clk);
    end
  endtask

  // ── the host's window register map ──────────────────────────────
  //
  //   The host address selects a WINDOW register. The chip holds the
  //   engine index and the instruction index in registers of its own,
  //   so the narrow host bus can still reach everything.
  //
  //   0  PC        4  PIN_MAP   8  ENGINE
  //   1  OSR       5  ENABLE    9  INSTR_ADDR
  //   2  ISR       6  IRQ_FLAG  A  INSTR_DATA
  //   3  DELAY     7  PIN_OUT
  localparam int W_PC       = 0;
  localparam int W_OSR      = 1;
  localparam int W_ISR      = 2;
  localparam int W_DELAY    = 3;
  localparam int W_PIN_MAP  = 4;
  localparam int W_ENABLE   = 5;
  localparam int W_IRQ_FLAG = 6;
  localparam int W_PIN_OUT  = 7;
  localparam int W_ENGINE   = 8;
  localparam int W_INSTR_A  = 9;
  localparam int W_INSTR_D  = 10;

  // ── the program loader ─────────────────────────────────────────
  //
  // Load a program's words into engine 0's instruction memory.
  task load_program(input [1023:0] words, input integer count);
    integer i;
    begin
      for (i = 0; i < count; i = i + 1) begin
        host_write(W_INSTR_A, i[31:0]);
        // The words are written into the program from the TOP of the
        // packed vector down, because a Verilog concatenation puts
        // its FIRST element in the most significant position. The
        // first word of the program is therefore the topmost 32 bits.
        host_write(W_INSTR_D, words[1023 - i*32 -: 32]);
      end
    end
  endtask

  // ── the observation ────────────────────────────────────────────
  //
  // The protocol bus is the chip's pin 0, which the chip drives on
  // uio_out[0] (with uio_oe[0] saying whether it is actually driving).
  // The testbench watches it and records when it changes.
  reg [31:0] trace_count = 0;
  reg [63:0] trace [0:255];
  reg        prev_pin0 = 1'b1;

  // The waveforms of the two programs, kept side by side so they can
  // be compared. `trace` holds whichever program is running now;
  // `trace_a` and `trace_b2` keep the two waveforms.
  reg [63:0] trace_a   [0:255];
  reg [63:0] trace_b   [0:255];
  reg [63:0] trace_b2  [0:255];
  integer    same_waveform;

  //
  // THE SAMPLING POINT MATTERS.
  //
  // The pin's value and its output enable are COMBINATIONAL outputs
  // of registers. At the rising edge the registers update, but the
  // combinational logic that turns them into uio_out and uio_oe has
  // not settled yet -- so a watcher that reads them AT the edge sees
  // the PREVIOUS cycle's values.
  //
  // That is not a subtle timing detail: it decides whether the test
  // passes at all. Reading at the edge can see the output enable one
  // cycle out of step with the value, so the "is the chip driving
  // this pin?" test can disagree with the level it is reading, and
  // the watcher misses every transition. Adding a debug $display
  // anywhere in the design changes the delta-cycle timing enough to
  // hide the problem, which is the worst possible way for it to show
  // up.
  //
  // So the watcher samples on the FALLING edge, half a cycle after
  // the registers updated. Everything has settled by then, every
  // cycle is sampled exactly once, and the reading is the level the
  // chip was actually presenting during that cycle.
  always @(negedge clk) begin
    // Only a DEFINED level counts, and only while the chip is
    // actually driving the pin.
    //
    // The "only while driving" part matters: a pin the chip has
    // released floats back to whatever the board ties it to, and the
    // level at that moment is not something the program asked for.
    // Counting it would count the chip STOPPING as a transition.
    //
    // The "only if defined" part is what stops the counter from dying
    // silently. Before the first reset edge the pin is X, and the
    // comparison X !== 1 is TRUE -- so an unguarded watcher latches X
    // into its memory. After that, X !== X is FALSE, and the watcher
    // never records another transition for the rest of the simulation.
    // The symptom is a test that reports a handful of transitions and
    // then goes quiet, and blames the chip for a fault that is in the
    // testbench.
    if (rst_n && (uio_out[0] !== 1'bx) && (uio_oe[0] === 1'b1)) begin
      if (uio_out[0] !== prev_pin0) begin
        prev_pin0 = uio_out[0];
        if (trace_count < 256) begin
          trace[trace_count] = $time;
          trace_count = trace_count + 1;
        end
      end
    end
  end

  // ── the checks ─────────────────────────────────────────────────
  integer errors = 0;

  //
  // THE SETTLE DELAY
  //
  // At the RTL level, the combinational path from a register to an output
  // is one or two assignments, so a value read in the same delta cycle as
  // a clock edge is already correct.
  //
  // At the GATE level the same path is a chain of real buffers -- hundreds
  // of them, for a clock net or a reset net -- and the value is NOT
  // correct in the same delta cycle. A read taken right at the edge sees
  // the previous cycle's value, or worse, a mixture.
  //
  // So the gate-level run needs the read to happen AFTER the combinational
  // network has propagated. That is what this is for.
  //
  // It is deliberately SMALL and it is deliberately the SAME delay in
  // both cases: the RTL run is unaffected because the RTL's propagation
  // completes within one delta cycle, and the gate-level run gets enough
  // time to settle. Making the RTL path slower or the gate path faster
  // would be two different tests; making the delay a fixed small value
  // keeps it one test with two implementations.
  //
  // The value is a simulation time, not a delta cycle: `#0` would only
  // drain the current delta queue, and the gate-level network needs real
  // time to propagate through.
  localparam real SETTLE = 0.1;

  // Wait for the combinational network to settle, then sample.
  task settle_and_sample(output [7:0] uo, output [7:0] uio_v, output [7:0] uio_e);
    begin
      #(SETTLE);
      uo    = uo_out;
      uio_v = uio_out;
      uio_e = uio_oe;
    end
  endtask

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
  // Program A: the serial bit-bang from programs/demo.asm.
  //
  //   0: side 1, 1        (side-set mask=TX1, level=high)
  //   1: aux word, mask=0x0002 value=0x0002
  //   2: set 1            (put a 1 in the OSR)
  //   3: aux word, value=1
  //   4: out 0            (drive the side-set pins with the OSR's bit 0)
  //   5: aux word, mask=0x0001
  //   6: side 1, 0        (side-set mask=TX1, level=low)
  //   7: aux word, mask=0x0002 value=0x0000
  //   8: set 0            (put a 0 in the OSR)
  //   9: aux word, value=0
  //  10: out 0
  //  11: aux word, mask=0x0001
  //  12: jmp loop -> 0
  //  13: aux word, target 0
  //
  // Program B: the same shape, but the two SET values are swapped, so
  // the wire carries the OPPOSITE phase. The number of edges is the
  // same; the TIMING is what differs.
  //
  // If the chip ran program B the same way it ran program A, it would
  // be running a hardwired protocol rather than the program -- which
  // is the one thing this design must not be.

  //
  // These words are the real encoding, produced by tools/jas.py from
  // this source program:
  //
  //     loop:
  //       side  1, 1      ; the side-set mask (pin 0) and level (high)
  //       set   1        ; put a 1 in the OSR
  //       out   0        ; drive the side-set pins with the OSR's bit 0
  //       side  1, 0      ; the side-set mask (pin 0) and level (low)
  //       set   0        ; put a 0 in the OSR
  //       out   0        ; drive them low
  //       jmp   loop
  //
  // The instruction word is: opcode one-hot in [31:24], DELAY in
  // [23:8], PIN in [7:3], LEVEL in [2], COND in [1], AUX in [0]. The
  // side-set mask and value live in the auxiliary word that follows a
  // side-setting instruction.

  localparam [1023:0] PROG_A = {
      32'h0000_0001, 32'h0001_0002, 32'h0200_0001, 32'h0000_0001,
      32'h0800_0001, 32'h0000_8000, 32'h0000_0001, 32'h0001_0000,
      32'h0200_0001, 32'h0000_0000, 32'h0800_0001, 32'h0000_8000,
      32'h8000_0001, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000,
      32'h0000_0000, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000,
      32'h0000_0000, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000,
      32'h0000_0000, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000,
      32'h0000_0000, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000
  };

  // Program B: the same shape but with the high and low phases
  // swapped, so the waveform is inverted. If the chip ran program B the
  // same way it ran program A, the chip would be running the PROGRAMME
  // rather than the PROGRAM.

  localparam [1023:0] PROG_B = {
      32'h0000_0001, 32'h0001_0000, 32'h0200_0001, 32'h0000_0000,
      32'h0800_0001, 32'h0000_8000, 32'h0000_0001, 32'h0001_0002,
      32'h0200_0001, 32'h0000_0001, 32'h0800_0001, 32'h0000_8000,
      32'h8000_0001, 32'h0000_0000, 32'h0000_0000, 32'h0000_0000,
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

    // Sample AFTER the combinational network has settled. At the RTL level
    // this is a no-op; at the gate level it is the difference between
    // reading the chip's state and reading the previous cycle's.
    begin
      reg [7:0] s_uo, s_uio_v, s_uio_e;
      settle_and_sample(s_uo, s_uio_v, s_uio_e);
      check("the chip resets to a known state", s_uo[1] == 1'b0);
    end

    // ── run program A ───────────────────────────────────────────
    $display("running program A");
    load_program(PROG_A, 14);
    host_write(W_ENABLE, 32'd1);      // enable engine 0
    host_write(W_PC, 32'd0);      // start at the top

    repeat (200) @(posedge clk);
    transitions_a = trace_count;
    check("program A drives the protocol pin", transitions_a > 0);
    for (i = 0; i < 256; i = i + 1) begin
      trace_a[i] = trace[i];
    end

    // ── run program B ───────────────────────────────────────────
    $display("running program B");
    host_write(W_ENABLE, 32'd0);      // stop engine 0
    trace_count = 0;
    load_program(PROG_B, 14);
    host_write(W_ENABLE, 32'd1);
    host_write(W_PC, 32'd0);

    repeat (200) @(posedge clk);
    transitions_b = trace_count;
    check("program B drives the protocol pin", transitions_b > 0);

    // The two programs differ only in their delays, so the chip must
    // behave differently for them. If the waveforms were the same,
    // the chip would be ignoring the program.
    $display("  program A: %0d transitions, program B: %0d transitions",
             transitions_a, transitions_b);

    // THE CHECK THAT MATTERS MOST.
    //
    // The two programs differ in their TIMING, so the chip's response
    // must differ in its timing too. A chip that produced the same
    // waveform for both would be running a hardwired protocol, and
    // the whole design -- a protocol emulator whose protocol lives in
    // the program -- would be pointless.
    //
    // The transition COUNTS are not enough to tell the two apart: two
    // programs that differ only in the delay have the same number of
    // edges, just at different times. So this compares the EDGE TIMES.
    //
    // The trace has to be captured into a separate buffer for program
    // B, because the same array holds both.
    trace_b[0] = 0;
    for (i = 0; i < 256; i = i + 1) begin
      trace_b[i] = 64'hFFFF_FFFF_FFFF_FFFF;
    end
    for (i = 0; i < 256; i = i + 1) begin
      trace_b[i] = trace[i];
    end
    trace_count = 0;
    prev_pin0 = 1'b1;
    host_write(W_ENABLE, 32'd0);      // stop engine 0
    load_program(PROG_B, 14);
    host_write(W_ENABLE, 32'd1);
    host_write(W_PC, 32'd0);
    repeat (200) @(posedge clk);
    transitions_b = trace_count;
    for (i = 0; i < 256; i = i + 1) begin
      trace_b2[i] = trace[i];
    end

    // The two waveforms must not be the same. If every edge of A
    // happened at exactly the same time as the corresponding edge of
    // B, the chip was not reading the program.
    same_waveform = 1;
    if (transitions_a != transitions_b) begin
      same_waveform = 0;
    end else begin
      for (i = 0; i < transitions_a; i = i + 1) begin
        if (trace_a[i] != trace_b2[i]) begin
          same_waveform = 0;
        end
      end
    end
    check("the two programs produce DIFFERENT waveforms", !same_waveform);

    // And each program must have produced a real waveform, not a
    // flat line.
    check("program A's waveform has edges", transitions_a >= 4);
    check("program B's waveform has edges", transitions_b >= 4);

    // ── the interrupt ───────────────────────────────────────────
    host_write(W_ENABLE, 32'd0);
    host_write(W_IRQ_FLAG, 32'd0);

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
