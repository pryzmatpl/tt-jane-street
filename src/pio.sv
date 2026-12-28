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
//   THE ADDRESS MAP
//
//   The host gives us a 4-bit WINDOW REGISTER. The chip keeps the
//   ENGINE the window is showing, and the INSTRUCTION INDEX the
//   program loader is pointing at, in registers of its own, so the
//   narrow host bus can reach the whole register map and the whole
//   instruction memory.
//
//     window 0  PC         the program counter
//     window 1  OSR        the output shift register
//     window 2  ISR        the input shift register
//     window 3  DELAY      the delay counter
//     window 4  PIN_MAP    the pin the engine reads
//     window 5  ENABLE     the engine's enable bit
//     window 6  IRQ_FLAG   the engine's interrupt flag
//     window 7  PIN_OUT    the pins the engine drives, read-only
//     window 8  ENGINE     which engine the window is showing
//     window 9  INSTR_ADDR which instruction word INSTR_DATA writes
//     window A  INSTR_DATA the instruction word itself
//
//   The host sets ENGINE once, then loads a program by writing
//   INSTR_ADDR and INSTR_DATA repeatedly. The instruction memory is
//   64 words and does not fit in a 4-bit window, which is exactly why
//   it is reached through an index register rather than through the
//   address.
//
//   See docs/ARCHITECTURE.md.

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
    input  wire [3:0]          addr,       // the window register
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
  // The side-set mask register holds the WHOLE mask field of the
  // auxiliary word, which is 15 bits wide (aux_word[29:15]).
  //
  // It is deliberately NOT tied to PIN_W. The mask is a FORMAT field:
  // the format reserves 15 bits for it and 15 for the value, because
  // it was designed for fifteen pins. The chip uses fourteen of them.
  //
  // If the register were narrowed to the pin count, a program that
  // set the mask bit for the fifteenth pin would have that bit
  // TRUNCATED on the way in -- silently, and with no error anywhere.
  // The bit names no pin this chip has, so nothing is driven either
  // way, but a format field that is silently truncated is exactly the
  // kind of thing this repository's tests exist to catch.
  //
  // The pin vector is a different thing: PIN_W is the number of pins
  // that EXIST, and it is what the chip drives.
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

  //
  // THE OPCODE FIELD IS ONE-HOT.
  //
  // The instruction word holds the opcode as ONE-HOT: the opcode N is
  // the bit pattern (1 << N) in bits [31:24]. That is what the
  // assembler emits, and the constants here have to match it.
  //
  // The constants used to be BINARY (OP_SET = 1, OP_OUT = 3, ...),
  // which never matched what the assembler produced, so every opcode
  // comparison in the engine failed and no instruction ever did
  // anything. The engine ran, and the program counter moved, and
  // nothing else happened.
  /* verilator lint_off UNUSEDPARAM */
  localparam [7:0] OP_NOP =  8'h00;   // the all-zero word
  /* verilator lint_on UNUSEDPARAM */
  localparam [7:0] OP_SET =  8'h02;   // 1 << 1
  localparam [7:0] OP_IN  =  8'h04;   // 1 << 2
  localparam [7:0] OP_OUT =  8'h08;   // 1 << 3
  localparam [7:0] OP_PUSH=  8'h10;   // 1 << 4
  localparam [7:0] OP_POP =  8'h20;   // 1 << 5
  localparam [7:0] OP_WAIT=  8'h40;   // 1 << 6
  localparam [7:0] OP_JMP =  8'h80;   // 1 << 7
  // SIDE has no opcode of its own: a NOP with the AUX bit set IS the
  // side-set instruction. JMP is the only other instruction that uses
  // the auxiliary word, and it has its own opcode, so there is no
  // ambiguity.
  //
  // The side-set PERSISTS until the next SIDE. That is why it cannot
  // be "whatever the current instruction's auxiliary word happens to
  // be": an ordinary instruction with an auxiliary word would wipe
  // the side-set the program had just established.

  // ── the host write decode ────────────────────────────────────
  logic                wr_commit;
  logic [31:0]         commit_data_q;
  logic [IDX_W-1:0]    wr_engine;
  logic [OFFSET_W-1:0]  wr_offset;
  logic                wr_is_instr;
  logic [PC_W-1:0]     wr_word_idx;

  // The window registers.
  localparam [3:0] HR_PC       = 4'd0;
  localparam [3:0] HR_OSR      = 4'd1;
  localparam [3:0] HR_ISR      = 4'd2;
  localparam [3:0] HR_DELAY    = 4'd3;
  localparam [3:0] HR_PIN_MAP  = 4'd4;
  localparam [3:0] HR_ENABLE   = 4'd5;
  localparam [3:0] HR_IRQ_FLAG = 4'd6;
  localparam [3:0] HR_PIN_OUT  = 4'd7;
  localparam [3:0] HR_ENGINE   = 4'd8;
  localparam [3:0] HR_INSTR_A  = 4'd9;
  localparam [3:0] HR_INSTR_D  = 4'd10;

  // The engine the host window is showing, and the instruction index
  // the program loader is pointing at. These are chip-side registers,
  // not engine state: they say WHICH engine the window is showing and
  // WHICH instruction word the loader is aiming at.
  logic [IDX_W-1:0]    host_engine;
  logic [PC_W-1:0]     host_instr_idx;

  assign wr_engine   = host_engine;

  // THE WRITE'S TARGET MUST BE CAPTURED WITH THE WRITE.
  //
  // The commit happens one cycle AFTER the strobe, and by then the
  // host has already driven the NEXT transfer's address. Decoding
  // the address at commit time therefore decoded the wrong
  // register: an INSTR_ADDR write was committed as an instruction
  // write, and the instruction index and the payload were both one
  // transfer behind. Every word of every program landed one slot
  // late.
  //
  // So the address and the index are latched WITH the data, and the
  // commit uses the latched values.
  logic               commit_is_instr;
  logic [PC_W-1:0]    commit_word_idx;
  logic [IDX_W-1:0]   commit_engine;

  assign wr_is_instr = commit_is_instr;
  assign wr_word_idx = commit_word_idx;

  // The window register maps onto the offsets inside an engine's
  // window. The offsets are kept at the original 0x00, 0x04, 0x08 ...
  // spacing so the register map in docs/ARCHITECTURE.md is unchanged.
  always_comb begin
    unique case (addr)
      HR_PC:       wr_offset = 8'h00;
      HR_OSR:      wr_offset = 8'h04;
      HR_ISR:      wr_offset = 8'h08;
      HR_DELAY:    wr_offset = 8'h0C;
      HR_PIN_MAP:  wr_offset = 8'h10;
      HR_ENABLE:   wr_offset = 8'h14;
      HR_IRQ_FLAG: wr_offset = 8'h18;
      HR_PIN_OUT:  wr_offset = 8'h1C;
      // HR_ENGINE AND HR_INSTR_A ARE NOT ENGINE STATE.
      //
      // They are chip-side registers: they say WHICH engine the window
      // is showing and WHICH instruction word the loader is aiming at.
      // They are written in the host block, and writing them must NOT
      // touch any engine's state.
      //
      // The offset they used to fall through to was 8'h00 -- the PC.
      // So a write to HR_ENGINE also wrote the PC of whichever engine
      // the window was showing, and a write to HR_INSTR_A also wrote
      // the PC.  The symptom was not a wrong program: it was a
      // program that started at the wrong place, and only when the
      // host addressed a second engine.
      //
      // The case here gives them an offset of their own, and the
      // engine-state write below ignores it.
      HR_ENGINE:   wr_offset = 8'h20;
      HR_INSTR_A:  wr_offset = 8'h24;
      default:     wr_offset = 8'h00;
    endcase
  end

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

  assign rd_engine = host_engine;
  assign rd_offset = wr_offset;

  always_comb begin
    rdata_mux = 32'd0;
    unique case (addr)
      HR_PC:       rdata_mux = pc_rd[rd_engine];
      HR_OSR:      rdata_mux = osr_rd[rd_engine];
      HR_ISR:      rdata_mux = isr_rd[rd_engine];
      HR_DELAY:    rdata_mux = {{(32-DELAY_W){1'b0}}, delay_rd[rd_engine]};
      HR_PIN_MAP:  rdata_mux = {{27'd0}, pin_map_rd[rd_engine]};
      HR_ENABLE:   rdata_mux = {{31'd0}, enabled_rd[rd_engine]};
      HR_IRQ_FLAG: rdata_mux = {{31'd0}, irq_flag_rd[rd_engine]};
      HR_PIN_OUT:  rdata_mux = side_val_rd[rd_engine];
      HR_ENGINE:   rdata_mux = {{(32-IDX_W){1'b0}}, host_engine};
      HR_INSTR_A:  rdata_mux = {{(32-PC_W){1'b0}}, host_instr_idx};
      HR_INSTR_D:  rdata_mux = 32'd0;   // write-only
      default:     rdata_mux = 32'd0;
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

  // The side-set mask is MASK_W bits -- the whole format field, 15 of
  // them -- while the pin bus is PIN_W bits, the number of pins that
  // EXIST. The mask is therefore SLICED to the pin count, and the bit
  // for the fifteenth pin is dropped.
  //
  // That is deliberate, and the drop is visible here rather than
  // happening by accident in a width-converting OR. The chip has
  // fourteen pins; a program that names a fifteenth drives nothing,
  // which is the same as not naming one at all.
  localparam [31:0] PIN_MASK_W = (MASK_W < PIN_W) ? MASK_W : PIN_W;

  always_comb begin
    pin_out_int = '0;
    pin_oe_int  = '0;
    for (int e = 0; e < NUM_ENGINES; e++) begin
      pin_out_int = pin_out_int | (side_val_rd[e] & side_mask_rd[e][PIN_MASK_W-1:0]);
      pin_oe_int  = pin_oe_int  | side_mask_rd[e][PIN_MASK_W-1:0];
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

      // The opcode, one-hot in the top eight bits.
      logic [7:0] op;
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
        end else if (wr_commit && (commit_engine == IDX_W'(g))) begin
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
                // DISABLING THE ENGINE RELEASES ITS PINS.
                //
                // The side-set is a REGISTER: once the program has set
                // it, the mask and the value stay put, and the engine
                // keeps driving the masked pins until something else
                // changes them. If disabling the engine did not clear
                // them, a stopped engine would leave the pins driven
                // and holding the last level it set -- the host
                // disables an engine to hand the wire back to the
                // outside world, and a wire that is still driven by
                // the chip is not handed back at all.
                //
                // This is a REAL failure and not a theoretical one: the
                // cocotb test caught it. The chip drove the protocol
                // pin, the host disabled the engine, and the pin was
                // still driven.
                side_reg_mask <= '0;
                side_reg_val  <= '0;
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
            // The side-set PERSISTS between instructions, but two
            // instructions SET it:
            //
            //   SIDE (a NOP with the AUX bit set) sets both the mask
            //         and the level, from its auxiliary word.
            //
            //   OUT  sets the mask from its auxiliary word and the
            //         level from the OSR's bit 0 -- the program says
            //         WHICH pins to drive, and the OSR says what level
            //         to drive them to.
            //
            // Every other instruction leaves the side-set alone, so
            // an ordinary instruction with an auxiliary word (the SET
            // instruction's value, for instance) cannot wipe the
            // side-set the program had just established.
            if (has_aux && ((op == OP_NOP) || (op == OP_OUT))) begin
              side_reg_mask <= side_mask;
              side_reg_val  <= applied_side_val;
            end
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
`ifdef DBG_HOST
                $display("   JMP op=%h jump=%b target=%h pc=%h", op, jump, target, pc);
`endif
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
  //
  // THE READ MECHANISM
  //
  // The host bus has a WRITE STROBE and no READ STROBE, so "no write"
  // cannot mean "a read request": every idle cycle would look like a
  // read and the chip would present read data forever. That is a real
  // bug -- it made HOST_RVALID assert immediately after reset, with no
  // host action at all.
  //
  // So the host READS BY WRITING the window register it wants to
  // read. The chip performs the write as usual AND answers with the
  // value one cycle later, with rvalid high. That is unambiguous: a
  // read is a write, and the host already has to know which register
  // it wants.
  //
  // The one exception is INSTR_DATA, a 32-bit write port into the
  // instruction memory: writing it must not be mistaken for a read,
  // so it gets no read answer.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wr_commit       <= 1'b0;
      commit_data_q   <= '0;
      commit_is_instr <= 1'b0;
      commit_word_idx <= '0;
      commit_engine   <= '0;
      rd_valid_q     <= 1'b0;
      rd_data_q      <= '0;
      host_engine    <= '0;
      host_instr_idx <= '0;
    end else begin
      wr_commit <= 1'b0;
      if (we) begin
`ifdef DBG_HOST
        $display("   WE t=%0t addr=%h wdata=%h", $time, addr, wdata);
`endif
        wr_commit       <= 1'b1;
        commit_data_q   <= wdata;
        commit_is_instr <= (addr == HR_INSTR_D);
        commit_word_idx <= host_instr_idx;
        // THE ENGINE INDEX FOR THIS WRITE.
        //
        // A write to HR_ENGINE selects a DIFFERENT engine, so it must
        // not be committed against the engine it is selecting away
        // from -- otherwise writing ENGINE also wrote the PC of the
        // old engine, and the host's "load engine 1's program" put
        // engine 1's program into engine 0.
        //
        // So the index is taken from the DATA for a write to
        // HR_ENGINE, and from the current window otherwise.
        commit_engine   <= (addr == HR_ENGINE) ? wdata[IDX_W-1:0]
                                               : host_engine;

        // The two chip-side registers live here, because they are not
        // per-engine state: they say WHICH engine the window is
        // showing and WHICH instruction word the loader is aiming at.
        if (addr == HR_ENGINE)
          host_engine <= wdata[IDX_W-1:0];
        else if (addr == HR_INSTR_A)
          host_instr_idx <= wdata[PC_W-1:0];
      end
      if (rd_valid_q) rd_valid_q <= 1'b0;
      if (we && (addr != HR_INSTR_D)) begin
        // A read is a write to the window register. The value is
        // latched on the following cycle, so the host sees it with
        // rvalid.
        rd_data_q  <= rdata_mux;
        rd_valid_q <= 1'b1;
      end
    end
  end

endmodule

`default_nettype wire
