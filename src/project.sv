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
//     uio[7:0]   8 bidirectional pins. uio[4:0] are the protocol bus --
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
  //   HOST_SEL    address bit 0
  //   HOST_A1     address bit 1
  //   HOST_A2     address bit 2
  //   HOST_ACK    the write was accepted
  //   HOST_RVALID the read data is valid on uio[7:4]

  wire host_we     = ui_in[0];
  wire [2:0] host_addr = {ui_in[3], ui_in[2], ui_in[1]};

  // ── the pin map ────────────────────────────────────────────────
  //
  // 15 protocol pins, in one flat vector, so the engine's PIN index is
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

  logic [31:0] pio_pin_out;
  logic [31:0] pio_pin_oe;
  logic [31:0] pio_rdata;
  logic        pio_rvalid;
  logic        pio_irq;

  // ── the host write path ───────────────────────────────────────
  //
  // The host's 32-bit data arrives as four nibbles on uio[7:4]. The
  // write is committed when HOST_WE is high, so the four nibbles must
  // have been presented first.

  logic [31:0] host_shift;
  logic [2:0]  host_nibble;
  logic        host_have_data;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      host_shift     <= '0;
      host_nibble    <= 3'd0;
      host_have_data <= 1'b0;
    end else begin
      if (host_we && host_have_data) begin
        // The write commits here, in the engine bank.
        host_have_data <= 1'b0;
        host_shift     <= '0;
        host_nibble    <= 3'd0;
      end else if (!host_we) begin
        // The host is presenting a nibble.
        host_shift[host_nibble*4 +: 4] <= uio_in[7:4];
        host_nibble    <= host_nibble + 3'd1;
        host_have_data <= (host_nibble != 3'd3);
      end
    end
  end

  // The engine bank sees the write as a single strobe with the full
  // 32-bit payload.
  logic        engine_we;
  logic [7:0]  engine_addr;
  logic [31:0] engine_wdata;

  assign engine_we    = host_we & host_have_data;
  assign engine_wdata = host_shift;
  assign engine_addr  = {host_addr, 5'd0};

  jane_street_pio #(
      .NUM_ENGINES (4),
      .WORDS       (64),
      .PIN_COUNT   (PIN_COUNT)
  ) u_pio (
      .clk    (clk),
      .rst_n  (rst_n),
      .we     (engine_we),
      .addr   (engine_addr),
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
    assign uio_out[g+4] = read_active ? read_shift[read_nibble*4 +: 4][g] : 1'b0;
    assign uio_oe[g+4]  = read_active;
  end

  // ── the unused inputs ─────────────────────────────────────────
  //
  // Listed so the tools do not warn. `ena` is always 1 when the design
  // is powered, so it gates nothing.
  wire _unused = &{ena, 1'b0};

endmodule

`default_nettype wire
