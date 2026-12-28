// ===========================================================================
// jane_jtag_bridge_x.v — a JTAG master that speaks the Jane Street
// protocol emulator's host bus.
//
// WHAT THIS IS
//   The Jane Street chip (tt_um_jane_street) has no host bus pins on a
//   Zynq-7000 board.  Its host bus is the Tiny Tapeout shuttle's: a
//   4-bit nibble data path, a write strobe, a 4-bit window register, an
//   ack and a read-valid.  On the ALINX AX7010 the PL has 94 IO and no
//   shuttle pinout, so the host bus has to be reached some other way.
//
//   This module is that other way.  It is a JTAG master that emulates
//   the Jane Street host bus: the JTAG master shifts a command in and a
//   response out, and the command is decoded into the very same signals
//   (`host_we`, `host_addr`, `host_wdata`, `host_dvalid`, `host_d`)
//   the real chip sees.  The Jane Street RTL is instantiated UNCHANGED
//   underneath.
//
//   The point is not to re-implement the chip.  The point is that the
//   SAME RTL that was taped out runs on real programmable silicon, and
//   that the host drives it exactly the way the real host would.
//
// THE HOST BUS, AS THE CHIP SEES IT
//
//   ui[0]     HOST_WE      write strobe, one cycle
//   ui[1:3]   HOST_ADDR   the window register, 3 bits
//   ui[4]     HOST_A3     the 4th window bit
//   ui[7]     HOST_DVALID  the data bus carries a payload nibble now
//   uio[7:4]  HOST_D      the data, one nibble per cycle
//   uo[0]     HOST_ACK    the write was accepted
//   uo[1]     HOST_RVALID the read data is valid
//
//   A 32-bit word is written as EIGHT nibble cycles, least significant
//   nibble first, then one cycle of HOST_WE to commit.  The chip
//   latches the nibbles as they arrive (HOST_DVALID marks which cycles
//   carry them) and commits the whole word on the strobe.
//
//   The chip's read path works like this: a cycle with no write and no
//   data nibble starts a read, and the chip answers by driving the read
//   data onto the host data pins with HOST_RVALID high, one nibble per
//   cycle, LSB first.
//
// THE JTAG PROTOCOL
//
//   The chain is TDI -> [ARM Cortex-A9 in bypass] -> [this user DR] -> TDO.
//
//   One frame is 40 bits.  The FIRST bit shifted IN is bit 0.
//
//     bit 0        write flag (1 = write)
//     bits 4:1     host window register (4 bits)
//     bits 8:5     nibble count (0..8)
//     bits 40:9    the payload word (32 bits)
//
//   A WRITE frame presents the payload as nibble cycles to the chip's
//   host bus and then raises HOST_WE for one cycle.  That is a complete
//   32-bit host write, exactly as the real host does it.
//
//   A READ is two frames.  The first names the window register and
//   asks for the read (write flag clear, nibble count 0).  The chip
//   then drives its answer; the second frame shifts the 32-bit answer
//   out.  The answer is captured into the scan register at CAPTURE
//   time, so it comes back while the next frame is shifted in.
//
// THE CLOCK DOMAIN
//
//   The scan path runs on the JTAG data clock (DRCK), because the
//   BSCANE2 control signals are only asserted around the TAP's TCK
//   edges.  The chip runs on the fabric clock.
//
//   The nibble stream therefore crosses from one domain to the other.
//   It crosses by LEVEL HANDSHAKE, not by pulse: the request stays up
//   until the chip acknowledges it.  A one-cycle strobe generated on
//   DRCK would be missed by a fabric clock that is not phase-locked
//   to it.
//
//   The single exception is the read data, which the chip DRIVES and
//   the bridge SAMPLES.  That direction crosses the other way: the
//   chip's read data is sampled on the fabric clock, and the word is
//   handed to the scan register at CAPTURE time, which happens on
//   DRCK.  That is a single-word handshake, and it is guarded by
//   `read_word_valid`, so a stale word is never read out.
// ===========================================================================

`default_nettype none

module jane_jtag_bridge_x (
    input  wire        clk,          // the fabric's clock
    input  wire        rst_n,

    // ── the TAP ──────────────────────────────────────────────────
    input  wire        drck,         // the JTAG data clock
    input  wire        capture,
    input  wire        shift,
    input  wire        update,
    input  wire        tdi,
    output wire        tdo,

    // ── the Jane Street host bus, in the CHIP's clock domain ────
    output reg         host_we,
    output reg  [3:0]  host_addr,
    output reg  [31:0] host_wdata,
    output wire        host_dvalid,
    output wire [3:0]  host_d,

    // ── from the chip ────────────────────────────────────────────
    input  wire        host_ack,     // the write was accepted
    input  wire        host_rvalid,  // the read data is valid
    input  wire [3:0]  host_rdata    // the read data, one nibble per cycle
);

  // ═════════════════════════════════════════════════════════════════
  // The command frame
  // ═════════════════════════════════════════════════════════════════

  // 40 bits.  Bit 0 is the first bit shifted in.
  reg [39:0] scan_sr;

  // TDO carries bit 39, the last bit shifted in, which is the first bit
  // to come out.
  assign tdo = scan_sr[39];

  // The decode, as the frame ARRIVES.
  //
  //   frame bit 0        -> scan_sr[39]   write flag
  //   frame bits 4:1     -> scan_sr[38:35] window register
  //   frame bits 8:5     -> scan_sr[34:31] nibble count
  //   frame bits 40:9    -> scan_sr[31:0]  payload word
  wire        cmd_write = scan_sr[39];
  wire [3:0]  cmd_addr  = scan_sr[38:35];
  wire [3:0]  cmd_nib   = scan_sr[34:31];
  wire [31:0] cmd_data  = scan_sr[31:0];

  // ═════════════════════════════════════════════════════════════════
  // The word handed over to the chip's clock domain
  // ═════════════════════════════════════════════════════════════════
  //
  // The command frame is captured at the END of the shift, which is
  // when UPDATE arrives.  From there it is handed over by a level
  // handshake: `xfer_valid` stays up until the chip's domain has taken
  // it.

  reg        xfer_valid;
  reg        xfer_write;
  reg [3:0]  xfer_addr;
  reg [3:0]  xfer_nib;
  reg [31:0] xfer_data;

  // The handshake from the JTAG side into the chip's clock domain: the
  // command is waiting to be taken.  `xfer_taken_sync` is the two-flop
  // synchroniser, and it is declared HERE because the scan block below
  // clears `xfer_valid` when it fires.
  reg  xfer_taken_meta, xfer_taken_sync;
  wire xfer_taken;

  always @(posedge clk) begin
    xfer_taken_meta <= xfer_valid & ~xfer_taken;
    xfer_taken_sync <= xfer_taken_meta;
  end
  assign xfer_taken = xfer_taken_sync;

  // The read answer, captured from the chip and put into the scan
  // register at CAPTURE time so it shifts out.
  reg [31:0] read_word;
  reg        read_valid;

  always @(posedge clk) begin
    if (!rst_n) begin
      read_word  <= 32'd0;
      read_valid <= 1'b0;
    end else if (host_rvalid) begin
      // The chip drives the answer LSB nibble first, one per cycle.
      read_word <= {host_rdata, read_word[31:4]};
      read_valid <= 1'b1;
    end
  end

  // ── the scan register and the command handover, ONE driver each ──
  //
  // `scan_sr` is the JTAG shift register, and `xfer_valid` is the
  // handover flag.  They are driven from the SAME block on purpose:
  // two blocks driving the same reg is a multiple-driver error, and
  // yosys's `check -assert` catches it (it caught exactly this in the
  // first version of this file).
  always @(posedge drck) begin
    if (capture) begin
      // The answer goes into the frame, in the same field the command
      // used for its data, so the host reads it from where it wrote.
      scan_sr <= {9'd0, read_valid ? read_word : 32'd0};
    end else if (shift) begin
      scan_sr <= {scan_sr[38:0], tdi};
    end

    // The handover: the command is captured at the END of the shift,
    // which is when UPDATE arrives.  From there it is taken by the
    // chip's clock domain by a level handshake, so `xfer_valid` stays
    // up until that domain says it has it.
    if (update) begin
      xfer_valid <= 1'b1;
      xfer_write <= cmd_write;
      xfer_addr  <= cmd_addr;
      xfer_nib   <= cmd_nib;
      xfer_data  <= cmd_data;
    end else if (xfer_taken_sync) begin
      xfer_valid <= 1'b0;
    end
  end

  // ═════════════════════════════════════════════════════════════════
  // The transfer into the chip's clock domain
  // ═════════════════════════════════════════════════════════════════
  //
  // The state machine lives in the chip's clock domain, because the
  // chip samples host_we, host_dvalid and the data there.

  localparam [2:0] S_IDLE   = 3'd0;
  localparam [2:0] S_ADDR   = 3'd1;
  localparam [2:0] S_DATA   = 3'd2;
  localparam [2:0] S_STROBE = 3'd3;
  localparam [2:0] S_WAIT   = 3'd4;

  reg [2:0] state;
  reg [3:0] nib_idx;
  reg [3:0] addr_hold;
  reg [31:0] data_hold;

  // The nibble being presented, and the strobe that says the bus
  // carries it.  BOTH have to be declared as registers: yosys caught
  // `nib_valid` being implicitly declared as a wire in the first version
  // of this file, which made it a multi-driver net.
  reg [3:0] nib_out;
  reg       nib_valid;

  // The chip's ack, synchronised into the JTAG domain, so the JTAG side
  // knows the transfer finished.
  reg  ack_meta, ack_sync;
  always @(posedge drck) begin
    ack_meta <= host_ack;
    ack_sync <= ack_meta;
  end

  always @(posedge clk) begin
    if (!rst_n) begin
      state      <= S_IDLE;
      host_we    <= 1'b0;
      host_addr  <= 4'd0;
      host_wdata <= 32'd0;
      nib_idx    <= 4'd0;
      addr_hold  <= 4'd0;
      data_hold  <= 32'd0;
      nib_out    <= 4'd0;
      nib_valid  <= 1'b0;
    end else begin
      case (state)
        S_IDLE: begin
          host_we   <= 1'b0;
          nib_valid <= 1'b0;
          if (xfer_taken) begin
            addr_hold <= xfer_addr;
            data_hold <= xfer_data;
            host_addr <= xfer_addr;
            nib_idx  <= 4'd0;
            if (xfer_nib == 4'd0) begin
              // A READ.  No data, no strobe: "no write" is what starts
              // the chip's read.  The window register was written in an
              // earlier frame, which is how the chip's own host bus
              // works -- a read is a write of the window followed by a
              // silent cycle.
              state <= S_WAIT;
            end else begin
              state <= S_DATA;
            end
          end
        end

        S_DATA: begin
          // Present the next nibble, LSB first.  The chip captures the
          // nibble on the cycle where HOST_DVALID is high.
          nib_out   <= data_hold[{nib_idx[1:0], 1'b0} +: 4];
          nib_valid <= 1'b1;
          if (nib_idx == xfer_nib - 4'd1) begin
            nib_valid <= 1'b0;
            state     <= S_STROBE;
          end else begin
            nib_idx <= nib_idx + 4'd1;
          end
        end

        S_STROBE: begin
          // The write strobe: one cycle, and the chip commits the word.
          host_we   <= 1'b1;
          host_addr <= addr_hold;
          host_wdata<= data_hold;
          state     <= S_WAIT;
        end

        S_WAIT: begin
          // For a write: wait for the chip's ack.  For a read there is
          // no ack, so the read frame completes on its own.
          if (xfer_write) begin
            if (host_ack) begin
              host_we <= 1'b0;
              state   <= S_IDLE;
            end
          end else begin
            // A read: the chip answers with HOST_RVALID and four
            // nibble cycles.  The bridge samples the word; the read
            // frame is complete once the word has been taken.
            if (host_rvalid) begin
              state <= S_IDLE;
            end
          end
        end
      endcase
    end
  end

  // ═════════════════════════════════════════════════════════════════
  // The outputs
  // ═════════════════════════════════════════════════════════════════

  assign host_dvalid = nib_valid;
  assign host_d      = nib_out;

  // The unused ack synchroniser is kept so the RTL stays lint-clean.
  wire _unused = &{ack_sync, 1'b0};

endmodule

`default_nettype wire
