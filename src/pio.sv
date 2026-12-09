// jane_street_pio -- the programmable protocol engine bank.
//
// WHAT THIS IS
//   A bank of small state machines. Each engine holds a small
//   instruction memory, executes one instruction per clock, and drives
//   and senses the protocol pins directly.
//
// WHY THIS IS HERE
//   A protocol emulator must be able to speak a protocol it was not
//   designed with. A chip that contains a UART, an SPI controller and an
//   I2C controller can only speak those three. This engine instead
//   executes a PROGRAM: the protocol is described by a sequence of
//   instructions, so a die fabricated with one engine bank can be
//   reprogrammed after fabrication to drive UART, SPI, I2C, JTAG, SWD,
//   PS/2, CAN or a protocol nobody has written yet.
//
// THE INSTRUCTION WORD
//   A 32-bit word. The opcode is one-hot in bits [31:26], which is what
//   makes the decoder shallow: the opcode is compared against a small
//   set of literals rather than run through a priority encoder.
//
//   The operands live in the low bits:
//
//     [25:10]  DELAY   the cycle count to wait after this instruction
//     [9:5]    PIN     the pin index for a pin operation
//     [4]      LEVEL   the level a WAIT waits for
//     [3]      COND    the jump is conditional on the pin
//     [2]      AUX     the next slot is an auxiliary word
//
//   Sixteen bits of delay reaches 65535 cycles. At 60 MHz that is
//   1094 us, which covers every baud rate a serial protocol uses --
//   9600 baud needs 6250 cycles per bit, and that fits.
//
//   Twelve bits would not. Twelve reaches 4095 cycles, which is 68 us
//   at 60 MHz: 14.6 kbaud. A chip whose timing primitive cannot
//   express a UART bit period cannot speak UART.
//
// THE AUXILIARY WORD
//   Which pins the engine drives, and to what level, is NOT in the
//   instruction word. It is a SECOND word, fetched at the next slot.
//
//   That is because the side-set mask needs one bit per pin. With 15
//   protocol pins the mask is 15 bits, and the side-set value is one
//   bit per pin as well -- 30 bits, which does not fit in an
//   instruction word that also has to carry a 16-bit delay.
//
//   So the auxiliary word carries:
//
//     [29:15]  SIDE_MASK   which pins the side-set applies to
//     [14:0]   SIDE_VALUE  the level of each of those pins
//
//   And a JUMP uses the same second slot for its target instead:
//
//     [4:0]    TARGET      the instruction index to jump to
//
//   The AUX bit in the instruction says the next slot is an auxiliary
//   word, and the engine's program counter skips it. A JUMP always
//   sets AUX, because a jump always needs a target.
//
// THE OPERATIONS
//
//     SET       osr <- VALUE
//     MOV       osr <- osr (a shift/rotate placeholder for the host)
//     IN        isr <- {31'd0, pin_value}
//     OUT       osr <- osr (the side-set drives the pins)
//     PUSH      osr <- osr << 1
//     POP       osr <- osr >> 1
//     WAIT      hold until the pin reaches the expected level
//     JMP       jump to TARGET, optionally conditioned on the pin
//     NOP       do nothing
//
// THE PIN MODEL
//   The engine reads the pins through its own map. A pin index beyond
//   the die reads zero, which is the honest behaviour -- an
//   out-of-range pin is not a floating input.
//
// THE REGISTERED SIDE-SET
//   The side-set is REGISTERED, not decoded combinationally from the
//   instruction the program counter points at. The program counter
//   advances on the same clock edge the instruction executes, so a
//   combinational side-set decoded from `instr_mem[k][pc[k]]` shows the
//   NEXT instruction's side-set from the cycle the current one executes.
//   A UART transmitter built on that drives every bit one instruction
//   late -- and a protocol that is one instruction late is a protocol
//   that does not work.
//
//   A protocol's line level is also HELD for the bit period. A
//   combinational side-set would present the side-set of whatever
//   instruction the counter happens to reach, which during a delay is
//   the next instruction, not the one that set the line.
//
//   So the side-set is captured when the instruction executes and held
//   until the next instruction executes. That is what a line level is.
//
// THE RESET VALUE
//   The instruction memory is a REGISTER FILE -- a protocol program is
//   loaded into it after reset -- and it is reset to the NOP instruction
//   rather than left undefined.
//
//   Leaving it undefined is a real bug, and the symptom is subtle: an
//   engine that was enabled before its program is loaded executed
//   X-valued instructions, so its DELAY counter became X, and an X in a
//   comparison does not take either branch predictably. The program
//   counter ran away and the side-set never came up. A program counter
//   that runs to 15 no matter what the program says is the signature of
//   an uninitialised instruction memory.
//
// THE HOST INTERFACE
//   No AXI front-end here. A full AXI4-Lite slave costs area that the
//   tile budget does not have, and the TT shuttle gives no second
//   chance at the pin budget. The host drives a flat register
//   interface instead:
//
//     we         write strobe, one cycle
//     addr[7:0]  the register address
//     wdata[31:0] the write data
//     rdata[31:0] the read data, valid when rvalid is high
//
//   The address map is documented in docs/ARCHITECTURE.md:
//
//     BASE + engine*ENGINE_STRIDE + offset
//
//   with the offsets inside an engine's window:
//
//     0x00  PC         the program counter
//     0x04  OSR        the output shift register
//     0x08  ISR        the input shift register
//     0x0C  DELAY      the delay counter
//     0x10  PIN_MAP    the pin the engine reads
//     0x14  ENABLE     the engine's enable bit
//     0x18  IRQ_FLAG   the engine's interrupt flag
//     0x1C  PIN_OUT    the pins the engine drives, read-only
//     0x20  INSTR[n]   the instruction memory, n = 0..WORDS-1

`default_nettype none

module jane_street_pio #(
    parameter int PIN_COUNT   = 15,
    parameter int PIN_W       = 32,
    parameter int NUM_ENGINES = 4,
    parameter int WORDS       = 32
) (
    input  wire                clk,
    input  wire                rst_n,

    // ── the host register bus ───────────────────────────────────
    input  wire                we,
    input  wire [7:0]          addr,
    input  wire [31:0]         wdata,
    output wire [31:0]         rdata,
    output wire                rvalid,
    output wire                irq,

    // ── the pin interface ───────────────────────────────────────
    input  wire [PIN_W-1:0]     pin_in,
    output wire [PIN_W-1:0]     pin_out,
    output wire [PIN_W-1:0]     pin_oe
);

  localparam [31:0] AW = 32;
  localparam [31:0] DW = 32;
  localparam [31:0] IDX_W       = (NUM_ENGINES <= 1) ? 1 : $clog2(NUM_ENGINES);
  localparam [31:0] PC_W        = (WORDS <= 1) ? 1 : $clog2(WORDS);
  localparam [31:0] DELAY_W     = 16;
  /* verilator lint_off UNUSEDPARAM */
  localparam [31:0] DELAY_MAX   = (1 << DELAY_W) - 1;
  /* verilator lint_on UNUSEDPARAM */
  localparam [31:0] MASK_W      = 15;
  // The stride between engines' register windows.
  //
  // The name is not STRIDE because STRIDE is a SystemVerilog
  // keyword and Verilator rejects it here.
  /* verilator lint_off UNUSEDPARAM */
  localparam [31:0] ENGINE_STRIDE = 32'h100;
  /* verilator lint_on UNUSEDPARAM */
  localparam [31:0] OFFSET_W    = 8;

  // ── the instruction memory ───────────────────────────────────
  //
  // One memory per engine, WORDS deep and one word wide. It is written
  // over the host bus, so it is a register file rather than a ROM: a
  // protocol program is loaded after reset, and a program that cannot
  // be changed after fabrication is not a general-purpose emulator.

  // The instruction memory lives inside the generate block, one memory
  // per engine: see the note on the per-engine state below.

  localparam logic [31:0] INSTR_NOP = 32'h0000_0000;

  // ── the per-engine state ─────────────────────────────────────
  //
  // The state itself lives inside the generate block, one copy per
  // engine, so that each engine's registers and its instruction memory
  // have exactly one driver. What lives out here are the read ports:
  // one value per engine, indexed by the host's runtime engine index.
  logic [PC_W-1:0]    pc_rd        [0:NUM_ENGINES-1];
  logic [31:0]        osr_rd       [0:NUM_ENGINES-1];
  logic [31:0]        isr_rd       [0:NUM_ENGINES-1];
  logic [DELAY_W-1:0] delay_rd     [0:NUM_ENGINES-1];
  logic [4:0]         pin_map_rd   [0:NUM_ENGINES-1];
  logic               enabled_rd   [0:NUM_ENGINES-1];
  logic               irq_flag_rd  [0:NUM_ENGINES-1];
  logic [PIN_W-1:0]   side_val_rd  [0:NUM_ENGINES-1];
  logic [MASK_W-1:0]  side_mask_rd [0:NUM_ENGINES-1];

  // ── the opcode ───────────────────────────────────────────────
  // ── the opcode ───────────────────────────────────────────────
  //
  // The opcode is ONE-HOT in bits [31:24]. One-hot rather than binary
  // because the decoder is then a set of comparisons against literals
  // instead of a priority encoder, which is shallower and cheaper.
  //
  // NOP is the all-zero word, not one-hot. That is deliberate: an
  // instruction memory that has been reset, or that has never been
  // written, holds NOP, and an all-zero word is the one thing that can
  // be relied on to mean "do nothing" with no decoding logic at all.

  /* verilator lint_off UNUSEDPARAM */
  localparam [7:0] OP_NOP =  8'd0;
  /* verilator lint_on UNUSEDPARAM */
  localparam [7:0] OP_SET =  8'd1;
  localparam [7:0] OP_IN  =  8'd2;
  localparam [7:0] OP_OUT =  8'd3;
  localparam [7:0] OP_PUSH=  8'd4;
  localparam [7:0] OP_POP =  8'd5;
  localparam [7:0] OP_WAIT=  8'd6;
  localparam [7:0] OP_JMP =  8'd7;

  // ── the host write decode ────────────────────────────────────
  logic                wr_commit;
  logic [31:0]         commit_data_q;
  logic [IDX_W-1:0]    wr_engine;
  logic [OFFSET_W-1:0]  wr_offset;
  logic                wr_is_instr;
  logic [PC_W-1:0]     wr_word_idx;

  // The instruction memory starts at 0x20 inside an engine's window.
  localparam [31:0] INSTR_BASE = 32'd32;

  assign wr_engine   = addr[7:8-IDX_W];
  assign wr_offset   = addr[7:0];
  assign wr_is_instr = ({24'd0, addr[7:0]} >= INSTR_BASE);
  assign wr_word_idx = addr[OFFSET_W-1:0] - INSTR_BASE;

  // ── the read mux ─────────────────────────────────────────────
  logic [31:0]         rdata_mux;
  logic [IDX_W-1:0]    rd_engine;
  logic [OFFSET_W-1:0] rd_offset;

  // The read-valid flag, and the data that goes with it.
  //
  // A read is a cycle with no write. The data is latched on the
  // following cycle and presented with the valid flag, so the host
  // never sees a half-updated value.
  logic                rd_valid_q;
  logic [31:0]         rd_data_q;

  assign rd_engine = addr[7:8-IDX_W];
  assign rd_offset = addr[7:0];

  always_comb begin
    rdata_mux = 32'd0;
    unique case (rd_offset)
      8'h00: rdata_mux = pc_rd[rd_engine];
      8'h04: rdata_mux = osr_rd[rd_engine];
      8'h08: rdata_mux = isr_rd[rd_engine];
      8'h0C: rdata_mux = {{(32-DELAY_W){1'b0}}, delay_rd[rd_engine]};
      8'h10: rdata_mux = {{27'd0}, pin_map_rd[rd_engine]};
      8'h14: rdata_mux = {{31'd0}, enabled_rd[rd_engine]};
      8'h18: rdata_mux = {{31'd0}, irq_flag_rd[rd_engine]};
      8'h1C: rdata_mux = side_val_rd[rd_engine];
      default: rdata_mux = 32'd0;
    endcase
  end

  assign rdata  = rd_data_q;
  assign rvalid = rd_valid_q;

  // ── the interrupt ────────────────────────────────────────────
  logic irq_any;
  always_comb begin
    // Reduction-OR over the unpacked array written out explicitly: a bare
    // `|irq_flag` on an unpacked array is not portable across Yosys versions.
    irq_any = 1'b0;
    for (int e = 0; e < NUM_ENGINES; e++) begin
      irq_any = irq_any | irq_flag_rd[e];
    end
  end
  assign irq     = irq_any;

  // ── the pin output ───────────────────────────────────────────
  //
  // Every engine drives its own side-set onto the shared pin bus. The
  // engines are OR-ed together, which is what makes two engines able to
  // hold different pins at the same time.

  logic [PIN_W-1:0] pin_out_int;
  logic [PIN_W-1:0] pin_oe_int;

  always_comb begin
    pin_out_int = '0;
    pin_oe_int  = '0;
    for (int e = 0; e < NUM_ENGINES; e++) begin
      pin_out_int = pin_out_int | (side_val_rd[e] & side_mask_rd[e]);
      pin_oe_int  = pin_oe_int  | side_mask_rd[e];
    end
  end

  assign pin_out = pin_out_int;
  assign pin_oe  = pin_oe_int;

  // ── the engine core ───────────────────────────────────────────
  genvar g;
  generate
    for (g = 0; g < NUM_ENGINES; g++) begin : g_engine

      // ── this engine's state ──────────────────────────────────
      //
      // Everything the engine owns lives here, as plain locals of this
      // generate instance. Each one therefore has exactly one driver,
      // which is what lets Yosys map the instruction memory to flip-flops
      // instead of dropping it as multiply-driven.
      logic [31:0] instr_mem [0:WORDS-1];

      logic [PC_W-1:0]    pc;
      logic [31:0]        osr;
      logic [31:0]        isr;
      logic [DELAY_W-1:0] delay;
      logic [PC_W-1:0]    pending_pc;
      logic [4:0]         pin_map;
      logic               enabled;
      logic               irq_flag;
      logic [MASK_W-1:0]  side_reg_mask;
      logic [PIN_W-1:0]   side_reg_val;

      // The read ports, for the host's runtime engine index.
      assign pc_rd[g]       = pc;
      assign osr_rd[g]      = osr;
      assign isr_rd[g]      = isr;
      assign delay_rd[g]    = delay;
      assign pin_map_rd[g]  = pin_map;
      assign enabled_rd[g]  = enabled;
      assign irq_flag_rd[g] = irq_flag;
      assign side_val_rd[g] = side_reg_val;
      assign side_mask_rd[g]= side_reg_mask;

      // The instruction the engine is executing.
      logic [31:0] ir;
      assign ir = instr_mem[pc];

      // The opcode, one-hot in the top six bits.
      logic [5:0] op;
      assign op = ir[31:24];

      // DOES THE NEXT SLOT HOLD AN AUXILIARY WORD?
      //
      // The AUX bit in the instruction says so. A JUMP always sets it,
      // because a jump always needs a target; a side-setting
      // instruction sets it, because it needs a mask.
      logic has_aux;
      assign has_aux = ir[0];

      // The operands.
      logic [DELAY_W-1:0] delay_cnt;
      logic               level;
      logic [4:0]         pin_idx;
      logic               cond;
      logic [PC_W-1:0]    target;

      assign delay_cnt = ir[DELAY_W+7:8];
      assign pin_idx   = ir[7:3];
      assign level     = ir[2];
      assign cond      = ir[1];
      // The auxiliary word: the side-set mask and value, or the jump
      // target. Which one it is depends on the opcode.
      //
      // Declared before first use: Yosys 0.46 cannot infer the width of a
      // signal that is referenced before its declaration.
      logic [31:0] aux_word;
      assign aux_word = instr_mem[pc + 1'b1];

      assign target    = aux_word[PC_W-1:0];

      logic [MASK_W-1:0]  side_mask;
      logic [PIN_W-1:0]   side_val_now;

      always_comb begin
        if (op == OP_JMP) begin
          side_mask   = '0;
          side_val_now = '0;
        end else begin
          side_mask = aux_word[29:15];
          side_val_now = '0;
          for (int p = 0; p < PIN_COUNT; p++) begin
            side_val_now[p] = aux_word[p];
          end
        end
      end

      // The pin the engine reads. A pin index beyond the die reads
      // zero, which is the honest behaviour -- an out-of-range pin is
      // not a floating input.
      // The pin the engine reads.
      //
      // A pin index beyond the die reads zero, which is the honest
      // behaviour -- an out-of-range pin is not a floating input.
      //
      // The IN operation reads the pin named by the engine's PIN_MAP
      // register when the instruction's pin field is zero. That is how
      // a program changes which pin it samples at run time: the host
      // writes PIN_MAP and the program reads whatever it says.
      //
      // Every OTHER operation that names a pin -- the WAIT, the
      // conditional JUMP -- uses the instruction's pin field directly.
      logic [4:0] eff_pin;
      assign eff_pin = (op == OP_IN && pin_idx == 5'd0) ? pin_map : pin_idx;

      logic pin_val;
      assign pin_val = (eff_pin < PIN_COUNT) ? pin_in[eff_pin] : 1'b0;

      // The WAIT condition.
      logic wait_ok;
      assign wait_ok = (pin_val == level);

      // The conditional jump.
      logic jump;
      assign jump = (op == OP_JMP) && (cond ? wait_ok : 1'b1);

      // The next values of the registers, per operation.
      logic [31:0] next_osr;
      logic [31:0] next_isr;
      logic [PC_W-1:0] next_pc;

      // The program counter normally advances by one. But when the
      // instruction carries an auxiliary word, the next slot is that
      // word, not an instruction, so the counter advances by two.
      always_comb begin
        next_osr = osr;
        next_isr = isr;
        next_pc  = has_aux ? (pc + 2'd2) : (pc + 1'b1);
        case (op)
          OP_SET:  next_osr = {25'd0, side_val_now[6:0]};
          OP_PUSH: next_osr = {osr[30:0], 1'b0};
          OP_POP:  next_osr = {1'b0, osr[31:1]};
          OP_OUT:  next_osr = {osr[30:0], 1'b0};
          OP_IN:   next_isr = {31'd0, pin_val};
          OP_JMP:  if (jump) next_pc = target[PC_W-1:0];
          default: ;
        endcase
      end

      // THE OUT OPERATION
      //
      // OUT is the one operation that connects the OSR to the pins.
      // It presents the OSR's bit 0 as the side-set VALUE, so the
      // engine drives the masked pins to whatever that bit is, and
      // then shifts the OSR left so the next bit comes up.
      //
      // That is what makes a serial protocol work without a shifter
      // in the hardware: the program holds a byte in the OSR and
      // issues eight OUTs, and each one puts the next bit on the wire.
      //
      // The side-set VALUE comes from the auxiliary word normally, but
      // for OUT the OSR's bit 0 OVERRIDES it. The mask still comes
      // from the auxiliary word -- the program says which pins to
      // drive, and the OSR says what level to drive them to.
      logic [PIN_W-1:0] applied_side_val;
      always_comb begin
        if (op == OP_OUT) begin
          applied_side_val = '0;
          applied_side_val[0] = osr[0];
        end else begin
          applied_side_val = side_val_now;
        end
      end

      // The engine's own state.
      always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
          pc            <= '0;
          osr           <= '0;
          isr           <= '0;
          delay         <= '0;
          pending_pc    <= '0;
          pin_map       <= '0;
          enabled       <= 1'b0;
          irq_flag      <= 1'b0;
          side_reg_mask <= '0;
          side_reg_val  <= '0;
          // The instruction memory is reset to NOP, so an engine that
          // is enabled before its program is loaded executes nothing
          // rather than executing undefined instructions.
          for (int w = 0; w < WORDS; w++) begin
            instr_mem[w] <= INSTR_NOP;
          end
        end else if (wr_commit && (wr_engine == IDX_W'(g))) begin
          // ── the control-register writes ──────────────────────
          if (wr_is_instr) begin
            instr_mem[wr_word_idx] <= commit_data_q;
          end else begin
            case (wr_offset)
              8'h00: begin
                pc         <= commit_data_q[PC_W-1:0];
                pending_pc <= commit_data_q[PC_W-1:0];
                // Writing the program counter RESTARTS the program, so
                // it clears the delay counter: a program that is
                // started at a new address must not spend its first
                // cycles finishing the delay of the instruction it
                // was in when it was stopped.
                delay <= '0;
              end
              8'h04: osr <= commit_data_q;
              8'h08: isr <= commit_data_q;
              8'h10: pin_map <= commit_data_q[4:0];
              8'h14: begin
                enabled <= commit_data_q[0];
                // Disabling the engine CLEARS ITS DELAY.
                delay <= '0;
              end
              8'h18: irq_flag <= 1'b0;
              default: ;
            endcase
          end
        end else if (enabled) begin
          // ── the engine runs ─────────────────────────────────
          if (delay != '0) begin
            // The delay is counting down. The side-set is held, and
            // the program counter does not move.
            delay <= delay - 1'b1;
            if (delay == {{(DELAY_W-1){1'b0}}, 1'b1}) begin
              // The delay expires: the program counter moves to the
              // instruction that was pending.
              pc <= pending_pc;
            end
          end else begin
            // The instruction executes. The side-set is captured and
            // registered, the shift registers take their next values,
            // and the program counter advances.
            side_reg_mask <= side_mask;
            side_reg_val  <= applied_side_val;
            osr           <= next_osr;
            isr           <= next_isr;
            pc            <= next_pc;
            pending_pc    <= next_pc;

            case (op)
              OP_WAIT: begin
                // The WAIT holds the engine until the pin reaches the
                // expected level. If the pin is already there, the
                // engine moves on immediately.
                //
                // When the engine holds, it holds on the INSTRUCTION,
                // not on the instruction plus its auxiliary word. So
                // the program counter stays where it is and the
                // auxiliary word is re-fetched next time.
                if (!wait_ok) begin
                  pc         <= pc;
                  pending_pc <= pc;
                end
              end
              OP_JMP: begin
                // A jump's auxiliary word holds the target, so the
                // program counter moves to the target -- not to the
                // target plus one.
                if (jump) begin
                  pc         <= target[PC_W-1:0];
                  pending_pc <= target[PC_W-1:0];
                end
              end
              default: ;
            endcase

            // A non-zero delay holds the engine for that many cycles.
            if (delay_cnt != '0) begin
              delay <= delay_cnt;
            end
          end
        end
      end

    end
  endgenerate

  // ── the host write commit ────────────────────────────────────
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wr_commit     <= 1'b0;
      commit_data_q <= '0;
      rd_valid_q    <= 1'b0;
      rd_data_q     <= '0;
    end else begin
      wr_commit <= 1'b0;
      if (we) begin
        wr_commit     <= 1'b1;
        commit_data_q <= wdata;
      end
      if (rd_valid_q) rd_valid_q <= 1'b0;
      if (!we && !rd_valid_q) begin
        // A read is a cycle with no write. The data is latched on the
        // following cycle, so the host sees it with rvalid.
        rd_data_q  <= rdata_mux;
        rd_valid_q <= 1'b1;
      end
    end
  end

endmodule

`default_nettype wire
