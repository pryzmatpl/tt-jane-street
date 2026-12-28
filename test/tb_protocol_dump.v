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
  wire [7:0] uio_in;

  reg rst_n = 1'b0;

  reg        host_dvalid = 1'b0;
  reg [3:0]  host_d      = 4'd0;
  reg [3:0]  host_addr   = 4'd0;
  reg        host_we     = 1'b0;

  assign ui_in[0]   = host_we;
  assign ui_in[3:1] = host_addr[2:0];
  assign ui_in[4]   = host_addr[3];
  assign ui_in[7]   = host_dvalid;
  assign ui_in[6:5] = 2'd0;

  // The payload nibble rides on the chip's output pins.
  assign uio_out[7:4] = host_d;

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

  // ── the program file ───────────────────────────────────────────

  reg [1023:0] prog_file;
  reg [1023:0] out_file;
  reg [31:0]   prog_words [0:63];
  integer      prog_count;
  integer      eng;
  integer      ncycles;
  integer      fd;
  integer      cycle;
  integer      i;
  reg [31:0]   word;
  integer      rc;

  initial begin
    if (!$value$plusargs("prog=%s", prog_file)) begin
      $display("FATAL no +prog=<file>");
      $finish;
    end
    if (!$value$plusargs("out=%s", out_file)) out_file = "/tmp/wave.txt";
    if (!$value$plusargs("engine=%d", eng)) eng = 0;
    if (!$value$plusargs("cycles=%d", ncycles)) ncycles = 200000;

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

    // The engine starts at the top of its program.
    host_write(W_PC, 32'd0);
    host_write(W_ENABLE, 32'h1);

    // Run, and write one line per cycle.
    fd = $fopen(out_file, "w");
    for (cycle = 0; cycle < ncycles; cycle = cycle + 1) begin
      @(posedge clk);
      $fwrite(fd, "%0d %0d %0d %0d %0d %0d %0d\n",
              cycle,
              uio_out[0], uio_out[1], uio_out[2], uio_out[3],
              uio_out[4], uio_out[5]);
    end
    $fclose(fd);

    $display("tb_protocol_dump: wrote %0d cycles to %0s", ncycles, out_file);
    $finish;
  end

endmodule
