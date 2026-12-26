// tt_um_jane_street -- a programmable protocol-emulator ASIC.
//
// WHAT THIS IS
//   A chip whose job is to speak a SERIAL PROTOCOL, and to be able to
//   speak a protocol it was never told about at tape-out time.
//
//   The protocol lives in a PROGRAM. A bank of small state machines --
//   the PIO engines -- reads that program one instruction per clock and
//   drives the pins directly. There is no UART, no SPI controller and no
//   I2C controller in the silicon. A program that says "wait for the pin
//   to go high, then drive it low for 8 cycles" is a protocol, and the
//   same silicon will run it.
//
//   That is the property Jane Street asked for: after the die is made,
//   someone loads a new program and the chip speaks something nobody
//   predicted.
//
// THE TINY TAPEOUT INTERFACE
//   The TT shuttle gives 24 digital pins: 8 dedicated inputs, 8
//   dedicated outputs and 8 bidirectional, plus the clock and the
//   reset. The template also supplies an `ena`, which is always 1 when
//   the design is powered.
//
//   The split here is:
//
//     uio[7:0]   8 bidirectional pins. uio[3:0] are the protocol bus --
//                the engine bank drives them and samples them. uio[7:4]
//                carry the host program-loading bus.
//     ui[7:0]    8 inputs. ui[3:0] are the host bus (write strobe and
//                address); ui[7:4] are extra sampled-only protocol pins.
//     uo[7:0]    8 outputs. uo[0] is the host ack, uo[1] is the host
//                read-valid, uo[7:2] are extra driven-only protocol pins.
//
//   See docs/ARCHITECTURE.md for the full map and the reasoning.
//
// RESET
//   An ASIC's flops do not start at zero, so every piece of state here
//   is reset explicitly by rst_n. In particular the engine instruction
//   memories are reset to NOP: an engine that is enabled before its
//   program is loaded executes nothing rather than executing undefined
//   instructions.
//
// HOST CLOCKING
//   The host bus is asynchronous to clk. The host toggles the write
//   strobe and the chip samples it; the chip answers with an ack and a
//   read-valid. The host waits for the ack. There is no clock-domain
//   crossing because there is no host clock -- the host is a slow
//   microcontroller talking to a fast chip, and the handshake is what
//   makes that safe.
//
// THE ENABLE
//   `ena` is always 1 when the design is powered, so it is not used to
//   gate anything here. It is listed as unused so the tools do not
//   warn about it.

`default_nettype none

module tt_um_jane_street (
    // Dedicated inputs.
    input  wire [7:0] ui_in,    // 4 host bus + 4 sampled-only protocol pins

    // Dedicated outputs.
    output wire [7:0] uo_out,   // host ack, host read-valid, 6 protocol outputs

    // The bidirectional pins.
    input  wire [7:0] uio_in,   // the pin levels
    output wire [7:0] uio_out,  // the pin values the chip drives
    output wire [7:0] uio_oe,   // the pin output enables, active high

    // The enable, the clock and the reset.
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);

  // ── the host bus signals ──────────────────────────────────────
  //
  //   HOST_WE     write strobe, one cycle
  //   HOST_A0..2  the window register (3 bits, ui_in[3:1])
  //   HOST_A3     the 4th window bit, taken from ui_in[4]
  //   HOST_DVALID the data bus carries a payload nibble now, ui_in[7]
  //   HOST_ACK    the write was accepted
  //   HOST_RVALID the read data is valid on uio[7:4]
  //
  //   WHY THE ADDRESS IS FOUR BITS
  //
  //   The window has ELEVEN registers: the eight engine registers
  //   (PC, OSR, ISR, DELAY, PIN_MAP, ENABLE, IRQ_FLAG, PIN_OUT), plus
  //   ENGINE (which engine the window is showing), INSTR_ADDR (which
  //   instruction word the loader is pointing at) and INSTR_DATA (the
  //   instruction word itself). Eleven registers need four address
  //   bits, and the host bus only has three on ui_in[3:1].
  //
  //   The fourth bit comes from ui_in[4]. The host bus carries the
  //   write data on uio_in[7:4] in FOUR NIBBLE CYCLES, and then
  //   zeroes the data pins before raising the write strobe. So during
  //   the write cycle -- the only cycle in which the address matters
  //   -- the data pins are free and the host can put the 4th address
  //   bit on uio_in[4]. The chip samples the address at the write
  //   cycle, so it sees the bit before the data pins are needed
  //   again.
  //
  //   See docs/ARCHITECTURE.md for the window's contents.

  wire host_we     = ui_in[0];
  wire [2:0] host_addr = {ui_in[3], ui_in[2], ui_in[1]};

  // HOST_DVALID says "the data bus carries a payload nibble now".
  //
  // The host bus has a write strobe but no data-valid strobe, and the
  // chip cannot tell a nibble cycle from an idle cycle by looking at
  // the data pins: the host leaves them at zero between transfers,
  // and a zero is a legitimate nibble.
  //
  // So the host marks the nibble cycles. ui_in[7] is one of the
  // sampled-only protocol pins, which the chip only ever READS, so
  // the host can drive it while it loads a program -- which is
  // exactly when the protocols are not running. The protocol pin
  // rx3 reads whatever the host put there, and the host is expected
  // to leave the pins alone when the protocols ARE running.
  wire host_dvalid  = ui_in[7];

  // The 4th address bit rides on ui_in[4] -- one of the sampled-only
  // protocol pins. The chip only ever READS those pins, so the host
  // can drive one of them while it is loading a program, which is
  // exactly when the protocols are not running.
  wire host_addr3 = ui_in[4];

  // ── the pin map ────────────────────────────────────────────────
  //
  // 14 protocol pins, in one flat vector, so the engine's PIN index is
  // a plain 5-bit number that the program names directly.
  //
  //   [ 3:0]  the 4 protocol pins on the bidirectional bus, uio[3:0]
  //   [ 7:4]  the 4 sampled-only protocol pins, ui_in[7:4]
  //   [13:8]  the 6 driven-only protocol pins, uo_out[7:2]
  //
  // The bidirectional pins come first, so the first four pin numbers --
  // the ones a one-wire protocol would use -- are the ones that can both
  // drive and sample.

  localparam [31:0] PIN_COUNT = 14;

  logic [PIN_COUNT-1:0] pin_in;

  // ── the engine bank ───────────────────────────────────────────
  //
  // Four engines, 64 instruction words each. The register file is
  // 4 * 64 * 32 = 8192 flip-flops, which is what fits in a tile with
  // room to spare; see docs/AREA-BUDGET.md for the measurement.

  // The engine bank's pin vectors are exactly as wide as the pin
  // count. They were 32 bits wide while the module's ports are
  // PIN_COUNT bits, so Icarus reported "Padding 18 high bits of the
  // expression" on every elaboration.
  logic [PIN_COUNT-1:0] pio_pin_out;
  logic [PIN_COUNT-1:0] pio_pin_oe;
  logic [31:0] pio_rdata;
  logic        pio_rvalid;
  logic        pio_irq;

  // ── the host write path ───────────────────────────────────────
  //
  // The host's 32-bit data arrives as four nibbles on uio[7:4]. The
  // write is committed when HOST_WE is high, so the four nibbles must
  // have been presented first.

  // The 32-bit payload arrives as four nibbles on uio[7:4], least
  // significant nibble first, and then the host raises the write
  // strobe for one cycle.
  //
  // HOW THE CHIP KNOWS WHICH CYCLES CARRY DATA
  //
  // The host bus has no "data valid" strobe, so the chip cannot tell
  // a nibble cycle from an idle cycle by looking at the data pins
  // alone. But it CAN see the ADDRESS, and the host's protocol gives
  // the address a job the data pins do not: the host sets the
  // address at the START of a transfer and holds it until the strobe.
  //
  // So the chip watches the address. When the address CHANGES, a
  // transfer has just started, and the next four cycles carry the
  // four payload nibbles. The chip captures exactly those four and
  // ignores everything else.
  //
  // Two earlier attempts at this were wrong:
  //
  //   * Counting nibble cycles without a resync point. The count ran
  //     away whenever the host left the strobe low between transfers,
  //     and the count's phase relative to the host's nibbles was
  //     never established. Every write was scrambled.
  //
  //   * Keeping a rotating window of the last four nibbles seen. The
  //     host idles with the data pins at zero between transfers, so
  //     the window filled with zeros and the payload was lost.
  //
  // The address-change resync has neither problem: it has an
  // unambiguous trigger, and it captures a fixed number of cycles.
  logic [39:0] host_hist;       // the nibbles of the current transfer
  logic [3:0]  host_nibble;     // how many nibbles have been captured
  logic        host_have_data;  // are all four in?
  logic [3:0]  host_addr_q;     // the address as last seen
  logic [3:0]  host_addr_latch; // the address of the CURRENT transfer
  logic        host_capture;    // is the nibble capture armed?

  // The engine bank sees the write as a single strobe with the full
  // 32-bit payload.
  //
  // THESE ARE DECLARED HERE, NOT BELOW, ON PURPOSE.
  //
  // `engine_addr` is read in the nibble-capture block above, and
  // Icarus -- which is what the cocotb test runs on -- rejects a
  // declaration that comes AFTER its use:
  //
  //   error: Unable to bind wire/reg/memory `engine_addr' in
  //          `tt_um_jane_street_cocotb.dut'
  //   : A symbol with that name was declared here.
  //          Check for declaration after use.
  //
  // That is a hard elaboration error, not a warning, so the cocotb
  // test did not compile and never ran. Verilog allows a
  // declaration-after-use in a module body, which is why the RTL
  // simulation and the synthesis both accepted it -- and why the bug
  // survived until the cocotb testbench was compiled with the same
  // module name as the chip.
  logic        engine_we;
  logic [3:0]  engine_addr;
  logic [3:0]  engine_addr_latched;
  logic [31:0] engine_wdata;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      host_hist      <= '0;
      host_nibble    <= 4'd0;
      host_have_data <= 1'b0;
      host_addr_q    <= 4'd0;
      host_capture   <= 1'b0;
    end else begin
      if (host_we) begin
        // THE WRITE STROBE. The payload is committed here.
        //
        // The history is cleared at the strobe, so each transfer
        // starts from a clean slate and the window cannot reach back
        // into the previous transfer.
        host_hist      <= 40'd0;
        host_nibble    <= 4'd0;
        host_have_data <= 1'b1;
        host_capture   <= 1'b0;
      end else if (host_dvalid && (host_nibble < 4'd8)) begin
`ifdef DBG_HOST
        $display("   CAP slot=%0d nib=%h t=%0t", host_nibble, uio_in[7:4], $time);
`endif
        // A PAYLOAD NIBBLE, into slot `host_nibble`.
        //
        // The host marks the nibble cycles with HOST_DVALID, so the
        // chip knows exactly which cycles carry the payload. It does
        // NOT have to infer it from the address, which is ambiguous:
        // the host may present the address and the first nibble on the
        // same edge, or on different edges, and the chip has to work
        // either way.
        host_addr_q    <= engine_addr;
        host_addr_latch<= engine_addr;
        host_hist      <= (host_hist & ~(40'hF << {host_nibble, 2'b00}))
                       | ((40'h0 | uio_in[7:4]) << {host_nibble, 2'b00});
        host_nibble    <= host_nibble + 4'd1;
        host_have_data <= 1'b1;
    end
    end
  end

  // The write strobe IS the write event. It must NOT be gated on
  // host_have_data: that flag is a REGISTER, so on the first strobe
  // after reset it is still low, and every write was one transfer
  // behind (and the very first one was dropped entirely).
  assign engine_we    = host_we;

  // The payload the engine bank sees IS the nibble history, read
  // combinationally. It has to be: the history is what the host
  // presented, and it is only complete at the strobe. Latching it
  // into a register first would present the engine bank with the
  // PREVIOUS transfer's payload, because a register's new value is
  // not visible until after the edge.
  assign engine_wdata = host_hist[31:0];
  assign engine_addr  = {host_addr3, host_addr};

  // The address the engine bank sees is the one LATCHED at the start
  // of the transfer, not the live one. By the time the write strobe
  // arrives the host may already have moved on to the next transfer's
  // address, and decoding the address at the strobe would decode the
  // WRONG register.
  assign engine_addr_latched = host_addr_latch;

  jane_street_pio #(
      .NUM_ENGINES (4),
      .WORDS       (64),
      .PIN_COUNT   (PIN_COUNT),
      // The pin vector is exactly as wide as the pin count. Leaving
      // PIN_W at its default of 32 made the module's ports 18 bits
      // wider than the signals connected to them, which Icarus
      // reported as "Padding 18 high bits of the port" on every
      // elaboration -- a warning that hid the real elaboration error
      // underneath it.
      .PIN_W       (PIN_COUNT)
  ) u_pio (
      .clk    (clk),
      .rst_n  (rst_n),
      .we     (engine_we),
      .addr   (engine_addr_latched),
      .wdata  (engine_wdata),
      .rdata  (pio_rdata),
      .rvalid (pio_rvalid),
      .irq    (pio_irq),
      .pin_in (pin_in),
      .pin_out(pio_pin_out),
      .pin_oe (pio_pin_oe)
  );

  // ── the host read path ────────────────────────────────────────
  //
  // A read is a cycle with no write and no data nibble. The chip
  // answers by driving the read data onto uio[7:4] and raising
  // HOST_RVALID.

  logic [31:0] read_shift;
  logic [2:0]  read_nibble;
  logic        read_active;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      read_shift  <= '0;
      read_nibble <= 3'd0;
      read_active <= 1'b0;
    end else begin
      if (pio_rvalid) begin
        read_shift  <= pio_rdata;
        read_nibble <= 3'd0;
        read_active <= 1'b1;
      end else if (read_active) begin
        read_nibble <= read_nibble + 3'd1;
        if (read_nibble == 3'd3) read_active <= 1'b0;
      end
    end
  end

  // ── the pin drivers ───────────────────────────────────────────
  //
  // The chip drives a pin when the engine bank says so. The
  // driven-only pins are always driven; the bidirectional pins follow
  // the engine's output-enable -- EXCEPT the four that carry the host
  // bus, which the host owns while a read is in flight.

  assign uo_out[0] = engine_we;                    // HOST_ACK
  assign uo_out[1] = pio_rvalid | read_active;     // HOST_RVALID
  assign uo_out[7:2] = pio_pin_out[13:8];          // 6 protocol outputs

  // The engine bank's pin vector.
  //
  // The engine bank and the chip use the SAME pin numbering, so the
  // mapping is a straight slice in both directions.
  //
  //   [ 3:0]  bidirectional: the level comes back on uio_in[3:0]
  //   [ 7:4]  sampled-only: the level comes from ui_in[7:4]
  //   [13:8]  driven-only: the chip drives them, so the level the engine
  //           samples is the level the chip itself is driving.
  assign pin_in[3:0]  = uio_in[3:0];
  assign pin_in[7:4]  = ui_in[7:4];
  assign pin_in[13:8] = pio_pin_out[13:8];

  // The 4 protocol pins on the bidirectional bus, uio[3:0].
  //
  // The host bus takes uio[7:4], so the protocol bus is uio[3:0]. The
  // two ranges must not overlap: a bit with two drivers is an error,
  // and the tools will say so.
  for (genvar g = 0; g < 4; g++) begin : g_proto_bidir
    assign uio_out[g] = pio_pin_out[g];
    assign uio_oe[g]  = pio_pin_oe[g];
  end

  // The four host-bus pins, uio[7:4]. The chip drives them while a
  // read is in flight; the host owns them the rest of the time.
  for (genvar g = 0; g < 4; g++) begin : g_host_bidir
    // A part-select with a variable base cannot be followed by a bit
    // select -- that is not legal Verilog. Index the shift register
    // directly instead: the bit we want is read_nibble*4 + g.
    assign uio_out[g+4] = read_active ? read_shift[read_nibble*4 + g] : 1'b0;
    assign uio_oe[g+4]  = read_active;
  end

  // ── the unused inputs ─────────────────────────────────────────
  //
  // Listed so the tools do not warn. `ena` is always 1 when the design
  // is powered, so it gates nothing.
  wire _unused = &{ena, 1'b0};

endmodule

`default_nettype wire
