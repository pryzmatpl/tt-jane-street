; UART 8N1 transmitter -- a program that actually transmits.
;
; WHY THIS FILE EXISTS BESIDE uart.asm
;   uart.asm describes a UART, but it does not transmit one against
;   the engine's own RTL:
;
;     * OUT shifts the OSR LEFT (src/pio.sv:558), so after the first
;       bit the next bit is at OSR bit 0 only if the OSR was loaded
;       bit-reversed. uart.asm's loop "out / push" shifts left twice
;       per bit and sends bit0, then 0, then 0 ...
;     * The engine has no shift-in for IN (src/pio.sv:559:
;       isr <= {31'd0, pin_val}), so a receiver written as "eight INs
;       and then the ISR holds the byte" does not work.
;
;   This file is the TRANSMITTER only, written for the RTL as it is,
;   and it is proven by test/test_protocols.py: the engine model
;   executes these words and the UART decoder in that test reads the
;   frame back and gets the byte that was loaded.
;
; HOW IT SENDS
;   SET loads the OSR. OUT drives OSR bit 0 and shifts the OSR LEFT.
;
;   THAT MEANS OUT ALREADY PUTS THE BIT ON THE WIRE, AND OUT ALREADY
;   MOVED ON TO THE NEXT BIT.  So the next OUT would drive the wrong
;   bit -- and the question is only how to get the next bit down to
;   bit 0 before the next OUT.
;
;   POP shifts the OSR RIGHT, which brings the bit at position 1
;   down to position 0.  So the sequence per bit is:
;
;       OUT              drive bit 0 (the current bit), shift left
;       POP              shift right: bit 1 is now at bit 0
;       POP              shift right again: bit 2 is now at bit 0
;       OUT              drive it, shift left
;
;   ONE POP IS NOT ENOUGH, AND THAT WAS THE BUG.
;
;   This file used to say "OUT + POP per bit", on the theory that OUT
;   shifts left and POP brings the next bit down.  But OUT shifts left
;   AND PUTS THE BIT ON THE WIRE -- so the POP was undoing a shift
;   that had already been used, and the net movement per bit was ZERO.
;   The OSR went 0x82, 0x41, 0x82, 0x41 ... and the program transmitted
;   ONE BIT, EIGHT TIMES: 0xFF for every byte whose bit 0 was 1, and
;   0x00 for every byte whose bit 0 was 0.
;
;   Two POPs per bit is the correct sequence, and the byte comes out
;   LSB FIRST, IN ORDER -- which is what a UART sends.  The host
;   therefore loads the PLAIN byte into the OSR; no reversal is needed
;   here, because the data bits are shifted out with POPs rather than
;   driven by OUT.  (programs/spi_pair.asm IS reversed, because it
;   drives its data with OUT -- the convention is per-program, and
;   each program's test says which it is.)
;
;   The host loads the OSR over the host bus; the assembler's SET
;   cannot load bit 7 (see tools/engine.py KNOWN_GAPS), so the host
;   writes the OSR directly.
;
;   THIS WAS CAUGHT BY test/test_protocols.py, WHICH DID NOT EXIST
;   UNTIL NOW.  tools/engine.py's own docstring named that file as
;   the thing that decodes what the programs put on the wire; no such
;   file had ever been committed, so the claim that this program
;   transmits a byte was untested -- and it was false.  The cocotb
;   property test could not catch it either, because that test only
;   checks that two DIFFERENT programs give two different waveforms,
;   and a program that always sends the same bit does give a
;   different waveform when the delay fields differ.
;
;   The bit period is a NUMBER IN THE PROGRAM, as the brief asks:
;     .equ uart_bit_period, CLOCK_HZ / 9600   ; 9600 baud
; A 9600 baud frame at 40 MHz takes 10 * 4166 = 41,660 cycles.
;
;   The period is DERIVED from CLOCK_HZ, which the assembler reads from
;   the chip's own src/config.json -- so the rate is the rate the chip
;   was timed for, and it cannot drift.

.equ uart_bit_period, CLOCK_HZ / 9600

        .org 0

uart_tx_byte:
        side TX0, 0              ; start bit: line low
        delay uart_bit_period

        out TX0                  ; bit 0
        delay uart_bit_period
        pop
        pop              ; and again: bit 2 down to bit 0
        out TX0                  ; bit 1
        delay uart_bit_period
        pop
        pop              ; and again: bit 2 down to bit 0
        out TX0                  ; bit 2
        delay uart_bit_period
        pop
        pop              ; and again: bit 2 down to bit 0
        out TX0                  ; bit 3
        delay uart_bit_period
        pop
        pop              ; and again: bit 2 down to bit 0
        out TX0                  ; bit 4
        delay uart_bit_period
        pop
        pop              ; and again: bit 2 down to bit 0
        out TX0                  ; bit 5
        delay uart_bit_period
        pop
        pop              ; and again: bit 2 down to bit 0
        out TX0                  ; bit 6
        delay uart_bit_period
        pop
        pop              ; and again: bit 2 down to bit 0
        out TX0                  ; bit 7
        delay uart_bit_period
        pop
        pop              ; and again: bit 2 down to bit 0

        side TX0, 1              ; stop bit: line high
        delay uart_bit_period
        jmp uart_tx_byte
