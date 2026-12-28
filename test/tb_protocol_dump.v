`default_nettype none

// tb_protocol_dump -- run ONE program on the RTL and dump its waveform.
//
// WHY THIS EXISTS
//
//   The protocol tests in test/test_protocols.py and
//   test/test_protocol_examples.py run the programs against
//   tools/engine.py, which is a MODEL of the engine.  The model is
//   written from src/pio.sv, and tools/check_asm_rtl.py checks the
//   ASSEMBLER against the RTL -- but the model's EXECUTION was never
//   checked against the RTL's.
//
//   So this testbench closes that gap: it loads a program into the
//   REAL RTL over the real host bus, runs it, and writes the pin
//   levels out one per cycle.  The Python decoders then read THAT file
//   with the same receivers they use for the model, so a program that
//   works on the model and not on the silicon is caught.
//
//   The output format is one line per cycle:
//
//       <cycle> <pin0> <pin1> <pin2> <pin3> <pin4> <pin5>
//
//   with the pin levels as 0 or 1.
//
// THE HOST BUS
//
//   The chip's host bus is:
//
//     ui_in[0]     HOST_WE     write strobe
//     ui_in[3:1]   HOST_A0..2  the window register (3 bits)
//     ui_in[4]     HOST_A3     the 4th window bit
//     ui_in[7]     HOST_DVALID the data bus carries a payload nibble
//     uio_out[4:7] HOST_D     the payload nibble
//
//   The nibble goes on the chip's OUTPUT pins, not its input pins --
//   the protocol bus is bidirectional and the host owns the four
//   pins uio[3:0] while a write is in flight.  The mapping and the
//   reasoning are in test/tb_jane_street.v and src/project.sv.
//
// THE PARAMETERS
//
//       +prog=<hex file>      the program's words, one hex word per line
//       +engine=<n>           which engine to load it into (default 0)
//       +cycles=<n>           how many cycles to run
//       +out=<file>           where to write the waveform
//
// EVERY DRIVER SIGNAL IS ASSIGNED WITH A NON-BLOCKING ASSIGNMENT.
//
//   This is not a style choice.  A blocking assignment in the same
//   region as the chip's always_ff races with it, and the write is
//   silently lost -- which made the chip's own testbench unreliable
//   once already, with every instruction word landing in slot 0.

module tb_protocol_dump;

  localparam int CLK_PERIOD = 10;
  reg clk = 1'b0;
  always #(CLK_PERIOD/2) clk = ~clk;

  reg  [7:0] ui_in;
  wire [7:0] uo_out;
  wire [7:0] uio_out;
  wire [7:0] uio_oe;

  reg rst_n = 1'b0;

  reg        host_dvalid = 1'b0;
  reg [3:0]  host_d      = 4'd0;
  reg [3:0]  host_addr   = 4'd0;
  reg        host_we     = 1'b0;

  // The cycle counter, so the header can say when each engine was
  // enabled.  It is declared HERE because the host_write task below
  // uses it, and Verilog does not allow a declaration after a use --
  // Icarus rejects it with an error that points at the task rather
  // than at the real cause.
  // The simulation cycle counter.  It counts CLOCK EDGES, not host
  // writes: a host write takes eleven cycles, and the offset between
  // the model and the RTL -- and the skew between the two engines of a
  // pair -- is measured in CLOCK cycles.
  integer    cycle_count = 0;
  always @(posedge clk) cycle_count <= cycle_count + 1;

  // THE HOST'S DATA NIBBLES go onto the four bidirectional pins, and
  // the write payload rides on uio_in[7:4], one nibble per cycle.
  // uio_in[3:0] are the protocol pins, and the chip drives them, so
  // the host leaves them alone.
  //
  // EVERY SIGNAL IS DECLARED BEFORE IT IS USED.  Verilog allows a
  // declaration-after-use inside a module body and some tools accept
  // it, but Icarus does not, and the error it gives ("unable to bind
  // wire/reg/memory") hides the real problem.  The chip's own
  // testbench has the same note for the same reason.
  wire [7:0] uio_in;

  // THE HOST'S PROTOCOL PINS.
  //
  // Three of the ten protocols are HOST-DRIVEN: LIN and JTAG are
  // clocked by the host, and one-wire's slave answers on the master's
  // own wire.  In each case the chip SAMPLES a pin the host drives.
  //
  // The host's pin levels ride on uio_in[3:0], which is where the
  // chip reads the bidirectional protocol bus from.  A host pin that
  // the chip is NOT driving at the moment reads back as whatever the
  // host put there, which is exactly what a real bus does.
  reg [3:0] host_pins = 4'd0;

  assign uio_in = {host_d, 4'd0};

  // RX2 (pin 6) is a SAMPLED-ONLY pin: it comes from ui_in[6].
  // The tampled-only pins are 4..7 and they map to ui_in[7:4], so
  // pin 6 is ui_in[6].
  wire rx2 = host_pins[2];

  assign ui_in[0]   = host_we;
  assign ui_in[3:1] = host_addr[2:0];
  assign ui_in[4]   = host_addr[3];
  assign ui_in[7]   = host_dvalid;
  assign ui_in[6]   = rx2;
  assign ui_in[5]   = 1'b0;

  // ── the DUT ────────────────────────────────────────────────────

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

  // ── the host's window register map ──────────────────────────────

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

  task host_write(input [3:0] a, input [31:0] d);
    integer i;
    begin
      host_addr <= a;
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

  // THE HOST'S CLOCK, as a task the stimulus file calls.
  task host_clock_pulse(input integer half_cycles);
    integer k;
    begin
      for (k = 0; k < half_cycles; k = k + 1) begin
        host_pins[2] <= 1'b1;
        @(posedge clk);
      end
      for (k = 0; k < half_cycles; k = k + 1) begin
        host_pins[2] <= 1'b0;
        @(posedge clk);
      end
    end
  endtask

  // ── the program file ───────────────────────────────────────────

  // ── the host's stimulus ──────────────────────────────────────────
  //
  // THE HOST CLOCK.
  //
  // LIN and JTAG are clocked by the host, so the host has to produce a
  // clock.  It rides on host_pins[2] -- RX2 -- which is where the
  // JTAG program waits for TCK and where the LIN program waits for
  // the host's clock.
  //
  // THE HOST'S CLOCK HAS TO BE A SEPARATE PROCESS, not a loop inside
  // the initial block, because the program WAITS for the host's
  // clock: the chip holds until the pin reaches the level, so the
  // host has to keep clocking while the program is running.
  //
  // The clock is a square wave whose half-period is +hostclk= cycles.
  // It rides on host_pins[2] -- RX2 -- which is where the JTAG
  // program waits for TCK and where the LIN program waits for the
  // host's clock.
  integer    hostclk_period;
  integer    hostclk_half;
  reg        hostclk_running;

  // THE SAMPLED-ONLY PINS THE HOST DRIVES.
  //
  // RX0..RX3 are pins 4..7 and they come from ui_in[7:4].  Two of them
  // are already the host bus: ui_in[7] is HOST_DVALID and ui_in[4] is
  // HOST_A3.
  //
  //   RX1 = pin 5 -> ui_in[5]   free
  //   RX2 = pin 6 -> ui_in[6]   free
  //
  // So a host-driven program that waits on RX1 or RX2 can be driven.
  // One that waits on RX0 or RX3 cannot: those two pins carry the
  // host bus, and the chip reads them as the bus, not as protocol
  // pins.  The host bus is idle while the program runs, so driving
  // HOST_DVALID for a protocol reason would be read as a write.
  //
  // JTAG waits on RX2 -- TCK -- and that is ui_in[6], which is free.
  // LIN waits on RX0 -- the host's clock -- and that is ui_in[4],
  // which is HOST_A3.  The LIN program therefore cannot be driven by
  // this testbench without the host bus going quiet, and it is left
  // to a testbench that knows that.
  // THE CLOCK IS DIVIDED, not toggled every cycle.  Toggling every
  // posedge gives a period of TWO cycles whatever +hostclk= says, so
  // the host's clock would be 20 MHz -- far too fast for a program
  // that waits for it.  The counter makes the half-period the number
  // of cycles the plusarg asks for.
  integer hostclk_count = 0;

  always @(posedge clk) begin
    if (hostclk_running && hostclk_half > 0) begin
      hostclk_count <= hostclk_count + 1;
      if (hostclk_count >= hostclk_half - 1) begin
        hostclk_count <= 0;
        host_pins[2]  <= ~host_pins[2];
      end
    end else begin
      hostclk_count <= 0;
    end
  end

  // THE HOST'S DATA.
  //
  // host_pins[0] is RX0, which is where the JTAG program samples TDI.
  reg [3:0]  host_data_bits;
  integer    host_data_index;

  reg [1023:0] prog_file;
  reg [1023:0] prog_file2;
  reg [1023:0] out_file;
  reg [31:0]   prog_words [0:63];
  reg [31:0]   prog_words2 [0:63];
  integer      prog_count;
  integer      prog_count2;
  integer      eng;
  integer      ncycles;
  integer      fd;
  integer      cycle;
  integer      i;
  reg [31:0]   word;
  integer      rc;
  reg [31:0]   osr_value;
  integer      enable_cycle;
  integer      enable_cycle2;

  initial begin
    if (!$value$plusargs("prog=%s", prog_file)) begin
      $display("FATAL no +prog=<file>");
      $finish;
    end
    if (!$value$plusargs("out=%s", out_file)) out_file = "/tmp/wave.txt";
    if (!$value$plusargs("engine=%d", eng)) eng = 0;
    if (!$value$plusargs("cycles=%d", ncycles)) ncycles = 200000;
    if (!$value$plusargs("osr=%h", osr_value)) osr_value = 32'h0;
    if (!$value$plusargs("hostclk=%d", hostclk_period)) hostclk_period = 0;
    hostclk_half = hostclk_period;

    // Read the program's words, one hex word per line.
    prog_count = 0;
    fd = $fopen(prog_file, "r");
    if (fd == 0) begin
      $display("FATAL cannot open %0s", prog_file);
      $finish;
    end
    while (!$feof(fd) && prog_count < 64) begin
      word = 32'h0;
      rc = $fscanf(fd, "%h", word);
      if (rc != 1) break;
      prog_words[prog_count] = word;
      prog_count = prog_count + 1;
    end
    $fclose(fd);
    $display("tb_protocol_dump: %0d words, engine %0d, %0d cycles",
             prog_count, eng, ncycles);

    cycle_count = 0;
    enable_cycle = 0;
    enable_cycle2 = 0;

    // Reset.
    rst_n = 1'b0;
    repeat (10) @(posedge clk);
    rst_n = 1'b1;
    repeat (10) @(posedge clk);

    // Load the program into the chosen engine.
    host_write(W_ENGINE, eng[31:0]);
    for (i = 0; i < prog_count; i = i + 1) begin
      host_write(W_INSTR_A, i[31:0]);
      host_write(W_INSTR_D, prog_words[i]);
    end

    // The SECOND program, for the two-engine protocols: the data half
    // goes in engine 0 and the clock half in engine 1.  The two
    // engines' side-sets are OR-ed onto the shared pin bus, which is
    // how a protocol with two independent lines works on this chip.
    if ($value$plusargs("prog2=%s", prog_file2)) begin
      prog_count2 = 0;
      fd = $fopen(prog_file2, "r");
      if (fd == 0) begin
        $display("FATAL cannot open %0s", prog_file2);
        $finish;
      end
      while (!$feof(fd) && prog_count2 < 64) begin
        word = 32'h0;
        rc = $fscanf(fd, "%h", word);
        if (rc != 1) break;
        prog_words2[prog_count2] = word;
        prog_count2 = prog_count2 + 1;
      end
      $fclose(fd);
      $display("tb_protocol_dump: second program, %0d words", prog_count2);
    end

    // The OSR holds the byte the program transmits.  The host writes it
    // over the host bus, because the assembler's SET can only load
    // seven bits and a byte is eight.
    host_write(W_OSR, osr_value);

    // The engine starts at the top of its program.
    host_write(W_PC, 32'd0);

    // The second program, if there is one, goes into engine 1.
    if (prog_count2 > 0) begin
      // ONE WRITE IS ENOUGH, and it is enough because the RTL was
      // FIXED.  See the note in src/pio.sv: a write to HR_ENGINE used
      // to commit against the PREVIOUS engine index, so writing the
      // window to engine 1 and then loading a program put the program
      // into engine 0 -- and also wrote engine 0's PC, because
      // HR_ENGINE fell through to the PC's offset.
      host_write(W_ENGINE, 32'd1);
      for (i = 0; i < prog_count2; i = i + 1) begin
        host_write(W_INSTR_A, i[31:0]);
        host_write(W_INSTR_D, prog_words2[i]);
      end
      host_write(W_PC, 32'd0);
      host_write(W_ENGINE, 32'd0);
    end

    // BOTH ENGINES ARE ENABLED TOGETHER: the two halves of a paired
    // program have to start at the same moment, or the data slides
    // relative to the clock.
    //
    // The host bus is serial, so the two ENABLE writes are one host
    // write apart and the second engine therefore starts a few cycles
    // after the first.  That offset is REAL and the program has to
    // tolerate it, so the cycle at which each engine was enabled is
    // written into the waveform file's header and the Python side
    // aligns the model's trace to it.
    // EACH ENGINE IS ENABLED EXACTLY ONCE.
    //
    // The RTL's ENABLE write does three things: it sets the enabled
    // flag, it CLEARS THE DELAY, and it releases the pins.  So
    // enabling an engine that is already running does not leave it
    // alone -- it resets its delay counter, which shifts its phase
    // relative to the clock and destroys the alignment the two halves
    // of a paired program depend on.
    //
    // The first version of this testbench enabled engine 1 twice --
    // once to start it and once "to be sure" -- and the clock half's
    // phase was reset half way through, so the data slid relative to
    // the clock and the SPI receiver read the wrong bits.
    //
    // So: engine 0 first, then engine 1, and each exactly once.
    enable_cycle = cycle_count;
    host_write(W_ENABLE, 32'h1);
    enable_cycle = cycle_count;
    if (prog_count2 > 0) begin
      host_write(W_ENGINE, 32'd1);
      host_write(W_ENABLE, 32'h1);
      enable_cycle2 = cycle_count;
      host_write(W_ENGINE, 32'd0);
    end

    // THE HOST'S CLOCK STARTS HERE AND RUNS FOR THE WHOLE PROGRAM.
    hostclk_running = (hostclk_half > 0);

    // Run, and write one line per cycle.
    //
    // THE SAMPLE POINT IS THE NEGEDGE, and that is not a detail.
    //
    // Sampling at the posedge reads uio_out in the ACTIVE region of
    // the same edge the chip's always_ff updates in, so the value read
    // is whichever the scheduler happened to do first -- the OLD
    // value or the NEW one, at random.  A waveform read that way has
    // a one-cycle race at every transition, and comparing it against
    // the model gives a disagreement at every edge.
    //
    // The negedge is half a cycle away from either update, so the
    // value read is the one that was STABLE during the cycle.  That is
    // the value the pin really had, and it is what the model's trace
    // holds too.
    fd = $fopen(out_file, "w");
    // The header: the cycle at which each engine was enabled.  The
    // Python side aligns the model's trace to it, because the model
    // starts at cycle 0 and the RTL starts after the host has loaded
    // the program.
    $fwrite(fd, "# enable %0d %0d\n", enable_cycle, enable_cycle2);
    for (cycle = 0; cycle < ncycles; cycle = cycle + 1) begin
      @(negedge clk);
      $fwrite(fd, "%0d %0d %0d %0d %0d %0d %0d\n",
              cycle,
              uio_out[0], uio_out[1], uio_out[2], uio_out[3],
              uio_out[4], uio_out[5]);
    end
    $fclose(fd);
    hostclk_running = 1'b0;

    // The engine's own state, so a program that is not running is
    // distinguishable from one that runs but drives nothing.
    // A string literal cannot span lines in Verilog, so each $display
    // is one line.
    $display("tb_protocol_dump: pin bus %014x, output enable %014x", dut.u_pio.pin_out, dut.u_pio.pin_oe);
    // The generate array cannot be indexed by a variable in Verilog, so
    // the state of engine 0 is reported directly.  It is the engine
    // the example programs use.
    $display("tb_protocol_dump: engine0 pc=%0d osr=%08x en=%0b mask=%04x val=%04x instr0=%08x", dut.u_pio.g_engine[0].pc, dut.u_pio.g_engine[0].osr, dut.u_pio.g_engine[0].enabled, dut.u_pio.g_engine[0].side_reg_mask, dut.u_pio.g_engine[0].side_reg_val, dut.u_pio.g_engine[0].instr_mem[0]);

    $display("tb_protocol_dump: wrote %0d cycles to %0s", ncycles, out_file);
    $finish;
  end

endmodule
