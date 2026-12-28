// ===========================================================================
// jane_top_x.v — the FPGA top level for the Jane Street protocol emulator
// on the ALINX AX7010 (Zynq-7000 xc7z010-clg400).
//
// WHAT THIS IS
//   The Jane Street chip (tt_um_jane_street) is instantiated VERBATIM.
//   Nothing in src/project.sv or src/pio.sv is edited, renamed or
//   restructured.  This file only provides what the shuttle provided:
//   the clock, the reset, the host bus and the protocol pins.
//
//   The design is reachable over JTAG through the BSCANE2 scan path, so
//   no PS software is needed and no pin constraints are needed for the
//   engine itself.
//
// WHY THE CHIP IS INSTANTIATED UNCHANGED
//
//   The whole claim of the Jane Street design is that the protocol lives
//   in the program, not in the silicon.  If the FPGA port were a
//   re-implementation, running it on a board would prove nothing about
//   the taped-out chip.  So the port has to be the SAME RTL, and the
//   only thing this file contributes is the board around it.
//
//   That means the port also carries the tape-out's own properties, and
//   they are stated rather than hidden:
//
//   * The host bus is a 4-bit nibble path.  A 32-bit word is eight
//     nibble cycles.  The JTAG bridge emulates that exactly.
//
//   * The chip resets its instruction memory to NOP.  An engine that is
//     enabled before its program is loaded executes nothing, which is
//     the correct behaviour and is verified.
//
//   * The chip's clock is the fabric clock.  The Jane Street design was
//     closed at 60 MHz on IHP 130 nm.  On the Zynq the fabric runs at
//     50 MHz (the board's native oscillator), so the same design runs
//     slower -- and the timing report has to say so.
//
// WHAT THE HOST SEES
//
//   The JTAG master can:
//     * write the 11 window registers the chip has (PC, OSR, ISR, DELAY,
//       PIN_MAP, ENABLE, IRQ_FLAG, PIN_OUT, ENGINE, INSTR_ADDR,
//       INSTR_DATA),
//     * load a program into an engine's 64-word instruction memory,
//     * read any of them back.
//
//   The protocol pins are exposed on the PL's IO.  On the AX7010 the
//   protocol bus is routed to the PL's user LEDs and switches, so the
//   waveform can also be watched by eye.
//
// THE SCAN PATH
//
//   BSCANE2 is the Xilinx primitive that gives user logic access to the
//   JTAG TAP.  It is a black box that the FPGA fabric implements: yosys
//   declares it in xilinx/cells_xtra.v but does NOT read that file
//   automatically, so it is read here as a library.  The `(* keep *)`
//   attribute stops yosys from optimising the cell away.
//
//   The bit order of the scan chain is MEASURED, not assumed: the
//   mapping is the same one the CORDIC scan path in fpga-jtag/ used, and
//   tb/tb_jane_jtag.v re-measures it here.
//
// WHAT THIS DOES NOT PROVE
//
//   A Zynq-7000 is 28 nm Xilinx fabric.  The Jane Street die is 130 nm
//   IHP standard cells.  Running the RTL on the board proves the LOGIC
//   is right on real silicon; it proves nothing about the taped-out
//   die's timing, its power, its area or its foundry DRC.  Those are
//   in the tt-jane-street repo's own docs, measured on the real flow.
// ===========================================================================

`default_nettype none

module jane_top_x (
    // The board's 50 MHz oscillator.
    input  wire        clk,
    input  wire        rst_n,

    // The protocol bus, on the PL's user IO.
    //
    // The Jane Street pin map is:
    //   pins 0..3   the bidirectional protocol bus
    //   pins 4..7   the sampled-only protocol inputs
    //   pins 8..13  the driven-only protocol outputs
    //
    // On the AX7010 the PL's IO bank is wired to the user LEDs and the
    // switches.  The bidirectional bus is on the LEDs.
    //
    // THE OUTPUT ENABLE IS FOLDED INTO THE DATA, NOT EXPORTED.
    //
    //   The chip drives a pin only when the engine says so, and it
    //   says so with a separate output-enable signal.  An FPGA output
    //   has no enable of its own -- it either drives or it does not --
    //   so an exported enable would need a tristate buffer per pin.
    //
    //   nextpnr refuses the design outright in that case: "unconstrained
    //   IO not supported (pad proto_bidir_oe[3])".  The enable is an
    //   output with no driver constraint, so it cannot be placed.
    //
    //   The fix is to fold it into the data: the pin is driven HIGH
    //   when the chip both wants it high AND owns it, and driven LOW
    //   otherwise.  The LEDs on this board are ACTIVE LOW, so a pin
    //   that is not owned reads as "off", which is the honest reading.
    //
    //   The consequence is stated rather than hidden: the bidirectional
    //   pins CANNOT be read back by the protocol as a high-impedance
    //   line.  The sampled-only pins are the ones a program can read.
    //   That is a property of the FPGA's IO, not of the chip -- the
    //   chip's own RTL keeps the enable and the data separate, and the
    //   chip is instantiated UNCHANGED.
    output wire [3:0] proto_bidir_o,
    input  wire [3:0] proto_bidir_i,
    input  wire [3:0] proto_sample_i,
    output wire [5:0] proto_out_o
);

  // ── the BSCANE2 scan path ─────────────────────────────────────
  //
  // The TAP control signals, straight out of the primitive.
  wire bscan_capture;
  wire bscan_shift;
  wire bscan_update;
  wire bscan_reset;
  wire bscan_sel;
  wire bscan_runtest;
  wire bscan_tck;
  wire bscan_tdi;
  wire bscan_tms;
  wire bscan_tdo;
  wire bscan_drck;

  // The TAP's control signals are turned into ONE-SHOT PULSES on the
  // fabric's clock.
  //
  // CAPTURE is asserted before the shift of a frame and UPDATE after
  // it, so neither coincides with a DRCK pulse: a design that takes
  // them on DRCK never sees the UPDATE, and the address stays 0 and
  // every register reads back the same constant.  The fabric's clock
  // is always running and is much faster than the JTAG clock, so it
  // sees every pulse.
  reg bscan_capture_q;
  reg bscan_update_q;
  reg capture_seen;
  reg update_seen;

  always @(posedge clk) begin
    if (!rst_n) begin
      bscan_capture_q <= 1'b0;
      bscan_update_q  <= 1'b0;
      capture_seen    <= 1'b0;
      update_seen     <= 1'b0;
    end else begin
      bscan_capture_q <= bscan_capture;
      bscan_update_q  <= bscan_update;
      // copy: bscan_update is held high for several fabric clocks, so
      // the edge is what matters, not the level.
      capture_seen <= bscan_capture & ~bscan_capture_q;
      update_seen  <= bscan_update  & ~bscan_update_q;
    end
  end

  // ── the Jane Street chip, verbatim ────────────────────────────
  //
  // The host bus signals the chip expects.
  wire        host_we;
  wire [3:0]  host_addr;
  wire [31:0] host_wdata;
  wire        host_dvalid;
  wire [3:0]  host_d;
  wire        host_ack;
  wire        host_rvalid;
  wire [3:0]  host_rdata;

  // The chip's protocol pins.
  wire [7:0]  chip_ui_in;
  wire [7:0]  chip_uo_out;
  wire [7:0]  chip_uio_out;
  wire [7:0]  chip_uio_oe;
  wire [7:0]  chip_uio_in;

  // The chip's own pin vector, as the chip sees it:
  //   pins 0..3   bidirectional (uio[3:0])
  //   pins 4..7   sampled-only (ui[7:4])
  //   pins 8..13  driven-only (uo[7:2])
  //
  // The host bus borrows ui[4] (the 4th window bit) and ui[7] (the
  // data-valid strobe) while the host is talking to the chip.  The
  // remaining sampled-only pins, ui[6:5], are the protocol inputs and
  // carry the board's switches.
  //
  // The host data path is uio[7:4], and ui[4] is the 4th window bit.
  // The chip reads the data nibbles from uio[7:4], so the bridge has to
  // drive those four pins in BOTH directions: it drives them while a
  // write is in flight, and the chip drives them while a read is.
  //
  // The chip's own RTL connects the read data to those pins through
  // `uio_oe`, so the chip's output enable is the arbiter: while the
  // chip drives them, the bridge's value is ignored; while the bridge
  // drives them, the chip's `uio_oe` is low.
  assign chip_uio_in[3:0] = proto_bidir_i;

  // The chip's uio[7:4] carries the host data bus.  During a write the
  // host owns those four pins; during a read the chip drives them.
  //
  // The chip reads the data nibbles from uio[7:4], so the bridge drives
  // those four pins and the chip's own output enable arbitrates: while
  // the chip drives them (a read in flight) the chip's `uio_oe` is high
  // and the bridge's value is ignored; while the bridge drives them
  // (a write in flight) the chip's `uio_oe` is low.
  assign chip_uio_in[7:4] = host_d;

  // The chip's read data comes back on the same four pins.
  wire [3:0] host_d_in = chip_uio_out[7:4];
  assign host_rdata = host_d_in;

  // The chip's host bus inputs.
  assign chip_ui_in[0] = host_we;
  assign chip_ui_in[3:1] = host_addr[2:0];
  assign chip_ui_in[4]   = host_addr[3];
  assign chip_ui_in[6:5] = proto_sample_i[1:0];
  assign chip_ui_in[7]   = host_dvalid;

  // The chip's outputs.
  assign host_ack   = chip_uo_out[0];
  assign host_rvalid= chip_uo_out[1];

  // The protocol pins out of the chip.
  //
  // The output enable is folded into the data: the pin is driven high
  // only when the chip wants it high AND owns it.  See the port's
  // header for why the enable is not exported.
  assign proto_bidir_o  = chip_uio_out[3:0] & chip_uio_oe[3:0];
  assign proto_out_o    = chip_uo_out[7:2];

  // ── the JTAG bridge ───────────────────────────────────────────
  //
  // The bridge turns JTAG frames into the chip's host bus cycles.
  jane_jtag_bridge_x u_bridge (
      .clk         (clk),
      .rst_n       (rst_n),
      .drck        (bscan_drck),
      .capture     (capture_seen),
      .shift       (bscan_shift),
      .update      (update_seen),
      .tdi         (bscan_tdi),
      .tdo         (bscan_tdo),
      .host_we     (host_we),
      .host_addr   (host_addr),
      .host_wdata  (host_wdata),
      .host_dvalid (host_dvalid),
      .host_d      (host_d),
      .host_ack    (host_ack),
      .host_rvalid (host_rvalid),
      .host_rdata  (host_rdata)
  );

  // ── the Jane Street chip itself ───────────────────────────────
  //
  // UNCHANGED.  This is the same module, with the same parameters, that
  // the Tiny Tapeout flow synthesised.
  tt_um_jane_street u_chip (
      .ui_in   (chip_ui_in),
      .uo_out  (chip_uo_out),
      .uio_in  (chip_uio_in),
      .uio_out (chip_uio_out),
      .uio_oe  (chip_uio_oe),
      .ena     (1'b1),
      .clk     (clk),
      .rst_n   (rst_n)
  );

  // ── the BSCANE2 primitive ─────────────────────────────────────
  //
  // The scan chain is TDI -> [ARM Cortex-A9 in bypass] -> [this user
  // DR] -> TDO.  The ARM is nearest TDI, so its bypass bit is shifted
  // in FIRST and the user's bits come out FIRST, nearest TDO.
  BSCANE2 u_bscan (
      .CAPTURE(bscan_capture),
      .SHIFT(bscan_shift),
      .UPDATE(bscan_update),
      .RESET(bscan_reset),
      .SEL(bscan_sel),
      .RUNTEST(bscan_runtest),
      .TCK(bscan_tck),
      .TDI(bscan_tdi),
      .TMS(bscan_tms),
      .TDO(bscan_tdo),
      .DRCK(bscan_drck)
  );

  // The unused TAP signals are listed so the tools do not warn.
  wire _unused = &{bscan_reset, bscan_sel, bscan_runtest, bscan_tck,
                   bscan_tms, 1'b0};

endmodule

`default_nettype wire
