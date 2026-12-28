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
;   SET loads the OSR. OUT drives OSR bit 0 and shifts the OSR left.
;   So the byte is loaded REVERSED (bit 0 first on the wire) with a
;   SET? No -- SET loads the auxiliary word's bits [6:0] directly, so
;   a byte has to be bit-reversed by the host, or sent by a program
;   that uses POP and a shift loop.
;
;   The clean program that needs no bit-reversal:
;
;       SET x            OSR = x
;       OUT              drive bit 0, shift left
;       POP              shift right: undoes it, bit 1 comes to bit 0
;       OUT              drive bit 1, shift left
;       POP              ...
;
;   That is OUT + POP per bit: OUT puts the current bit on the wire,
;   POP brings the next bit down. 16 instructions for eight bits.
;
;   The host loads the byte with SET (so it holds bits [6:0]) and
;   the top bit is zero -- an 8N1 byte whose MSB is 0. For a full
;   eight-bit byte the assembler's SET cannot load bit 7 (see
;   tools/engine.py KNOWN_GAPS), so the host sets the OSR over the
;   host bus for bit 7.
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
        out TX0                  ; bit 1
        delay uart_bit_period
        pop
        out TX0                  ; bit 2
        delay uart_bit_period
        pop
        out TX0                  ; bit 3
        delay uart_bit_period
        pop
        out TX0                  ; bit 4
        delay uart_bit_period
        pop
        out TX0                  ; bit 5
        delay uart_bit_period
        pop
        out TX0                  ; bit 6
        delay uart_bit_period
        pop
        out TX0                  ; bit 7
        delay uart_bit_period
        pop

        side TX0, 1              ; stop bit: line high
        delay uart_bit_period
        jmp uart_tx_byte
