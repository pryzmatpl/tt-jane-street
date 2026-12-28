; SPI mode-0 master -- the byte in the OSR, verified by decode.
;
; MODE 0: CPOL=0 (clock idles low), CPHA=0 (data sampled on the rising
; edge). The master drives MOSI, clocks SCLK, and can read MISO.
;
; PINS:  MOSI = TX0 (pin 0), SCLK = TX1 (pin 1), MISO = RX0, CS_N = TX2
;
; WHY THE DATA AND THE CLOCK ARE ON TWO DIFFERENT ENGINES
;
;   This is the part of the design that took the longest to understand,
;   and it is worth writing down, because the answer is not obvious
;   from the instruction set.
;
;   The engine's OUT instruction sets the side-set's MASK from its
;   auxiliary word, but writes the LEVEL into side-set bit 0 only --
;   src/pio.sv:
;
;       if (op == OP_OUT) begin
;           applied_side_val = '0;
;           applied_side_val[0] = osr[0];
;       end
;
;   So OUT can put a DATA bit on pin 0 and on no other pin: with the
;   mask on pin 1 the level lands in bit 0 and pin 1 is driven LOW for
;   every data bit.
;
;   And the SIDE-SET cannot help, because a side-set replaces the WHOLE
;   side-set -- mask and value together -- so naming a second pin
;   drops the first one's mask:
;
;       out TX0        ; mask = {pin 0}, level = the data bit
;       side TX1, 1    ; mask = {pin 1}, level = 1  -- pin 0 is GONE
;
;   Within ONE engine, then, a data line and a clock line with
;   independent levels cannot both be driven.  The side-set's value is
;   a single literal applied to every pin it names.
;
;   THE ANSWER IS THE CHIP'S FOUR ENGINES.  The engine bank ORs the
;   engines' side-sets onto the shared pin bus:
;
;       pin_out_int |= (side_val_rd[e] & side_mask_rd[e]);
;       pin_oe_int  |= side_mask_rd[e];
;
;   So engine 0 drives the DATA line and engine 1 drives the CLOCK
;   line, and the chip's pin bus carries both at once.  That is what
;   the four engines are FOR: not four independent protocols, but four
;   independent LINES.  It is the same reason a real SPI controller has
;   a shifter and a clock generator rather than one state machine.
;
;   This file is therefore TWO programs, one per engine, and the host
;   loads engine 0 with the data half and engine 1 with the clock
;   half.  programs/spi_pair.asm shows the pair being driven together.
;
; WHY OUT + POP
;   OUT drives OSR bit 0 and shifts the OSR LEFT.  So OUT both puts the
;   bit on the wire AND moves on to the next bit.  POP shifts the OSR
;   RIGHT, which brings the bit at position 1 down to position 0.
;
;   ONE POP PER BIT IS CORRECT HERE.  The wire wants bit 0 first (OUT
;   drives bit 0), and after one POP the next bit is at bit 0, so the
;   next OUT drives the next bit.  One POP per bit, LSB first on the
;   wire.
;
;   (programs/uart_tx.asm needs TWO pops per bit, because a UART is
;   also LSB first but its OUT/POP pair was wrong in a different way --
;   see that file and test/test_protocols.py.)
;
; THE BIT PERIOD is a number in the program:
;   .equ spi_bit_period, CLOCK_HZ / 1000000   ; 1 MHz
; Half a period between the data change and the sample edge.
;
; The period is DERIVED from CLOCK_HZ, which the assembler reads from
; the chip's own src/config.json.

.equ spi_bit_period, CLOCK_HZ / 1000000
.equ spi_half_period, spi_bit_period / 2

        .org 0

; ── engine 0: the DATA line ───────────────────────────────────────
;
; Puts the byte's bits on MOSI, LSB first, one bit per OUT/POP pair.

spi_data:
        out TX0                  ; bit 0 on MOSI
        delay spi_half_period    ; let it settle
        pop                      ; bit 1 down to bit 0
        delay spi_half_period
        jmp spi_data

; ── engine 1: the CLOCK line ───────────────────────────────────────
;
; Generates SCLK in mode 0: idle low, and a rising edge every bit
; period.  The data half changes the MOSI level a half period before
; the rising edge, so the slave samples a stable bit.

spi_clock:
        side SCLK, 1             ; clock high: the rising edge
        delay spi_half_period
        side SCLK, 0             ; clock low
        delay spi_half_period
        jmp spi_clock
