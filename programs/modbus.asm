; Modbus RTU -- the frame, the character time, and the gap.
;
; WHAT THIS PROGRAM IS, AND WHAT IT IS NOT
;
;   It is the FRAME: the address byte, the function code, the register
;   address, the value, the character times between bytes, and the
;   3.5-character GAP that tells a Modbus receiver a frame has ended.
;
;   It is NOT a complete Modbus master, and the reason is an ARCHITECTURE
;   FINDING rather than an omission:
;
;       THE ENGINE HAS NO XOR.
;
;   Modbus RTU's error check is a CRC-16/ARC -- the reflected CRC-16
;   with polynomial 0xA001 -- and a CRC is *defined* in terms of XOR:
;
;       crc = (crc >> 1) ^ (0xA001 if crc & 1 else 0)
;
;   The instruction set has no XOR, no ADD, no SUBTRACT and no
;   COMPARE.  It has: a bit you can shift, a pin you can drive to a
;   literal, a pin you can read, and a branch on a pin's level.
;
;   The XOR can be *faked* on a pin -- drive a bit, read it back,
;   branch on it -- but the RESULT has to live somewhere, and the
;   accumulator is the OSR, which has no way to take an XOR into
;   itself.  So a CRC-16 would have to be computed by the HOST,
;   bit by bit, which makes the CRC the host's job rather than the
;   chip's, and the whole point of a protocol emulator is that the
;   protocol is in the CHIP.
;
;   So this program computes the frame and leaves the CRC to the host,
;   and says so in the file.  A protocol emulator that quietly shipped a
;   wrong CRC would be worse than one that names the limit.
;
;   WHAT THE PROGRAM DOES SHOW, AND IT IS THE INTERESTING PART
;
;   The frame gap.  Modbus RTU's own definition is in CHARACTER
;   times: a character is 11 bits -- one start, eight data, one stop,
;   one parity -- and the gap between frames is 3.5 characters.
;
;   At 9600 baud on the 40 MHz chip:
;
;       uart_bit_period = 40 000 000 / 9600    =  4 166 cycles
;       char_time      = 11 * uart_bit_period  = 45 826 cycles
;       frame_gap      = 3.5 * char_time       = 160 391 cycles
;
;   AND THE GAP DOES NOT FIT IN THE DELAY FIELD.  The delay is 16 bits
;   wide, so it tops out at 65 535 cycles, and the gap needs
;   160 391.  So the gap is emitted as THREE delays of a third of it
;   each.
;
;   That is not a workaround, it is a fact about the design that
;   follows from an earlier decision: the delay field is 16 bits
;   because 6 bits could not express a baud rate at all (9600 baud at
;   60 MHz is 6250 cycles), and 16 bits is enough for a BIT PERIOD but
;   not for a 3.5-CHARACTER GAP at 9600 baud.  A program that needed
;   the gap in one delay would have to change the hardware.
;
;   The three delays sum to the gap, and
;   test/test_protocol_examples.py asserts the sum, so a change to the
;   clock cannot leave the gap quietly wrong.
;
;   (The constant was first written (char_time * 7) / 24 -- a QUARTER
;   of the gap rather than a third -- so three delays came to 40 095
;   cycles and the frame gap was four times too short.  The test
;   caught it: it compares the symbol against gap/3, not against
;   itself.)
;
; THE PIN MAP
;
;     TX0   RS485 TX   the transmit line (a UART's TXD)
;     RX0   RS485 RX   the receive line (a UART's RXD)

.equ uart_bit_period, CLOCK_HZ / 9600
.equ modbus_char_time, 11 * uart_bit_period
.equ modbus_gap_third, (modbus_char_time * 7) / 6

        .org 0

; ── the frame ──────────────────────────────────────────────────────

modbus_frame:
        ; The byte to send is already in the OSR: the host loaded it
        ; over the host bus, because the assembler's SET cannot load
        ; bit 7 (see tools/engine.py KNOWN_GAPS) and a frame is more
        ; than seven bits wide.
        ;
        ; (The first version of this program did 'set 0x01' here to
        ; put the slave address in the OSR -- and the SET OVERWROTE the
        ; byte the host had loaded, so every frame carried the address
        ; and nothing else.  The program assembled, the waveform looked
        ; like a frame, and the payload was gone.)
        jmp modbus_send_byte

; ── one byte ───────────────────────────────────────────────────────
;
; The byte is in the OSR and goes out LSB first, which is what a UART
; sends and what the engine's OUT does natively: OUT drives the OSR's
; bit 0 onto the wire and shifts the OSR LEFT, so the wire carries bit
; 0 first.
;
; So the OSR holds the byte REVERSED, and the host puts it there.
; (programs/uart_tx.asm is NOT reversed -- it shifts with POPs rather
; than driving with OUT.  The convention is per-program.)

modbus_send_byte:
        ; The START BIT.  A UART frame begins with a period of LOW,
        ; and the receiver finds the frame by that edge.
        ;
        ; (The first version of this program went straight to the OUT,
        ; so the frame had no start bit at all: the receiver found the
        ; first falling edge in the middle of the DATA and decoded
        ; 0xFF from it.  The waveform looked like a frame -- it was
        ; just one bit out of place.)
        side TX0, 0              ; the start bit: line low
        delay uart_bit_period

        ; The eight data bits, LSB first.
        ;
        ; THE BITS ARE UNROLLED, and the reason is the instruction set:
        ; there is NO COUNTER.  The engine has no register that counts
        ; down and no conditional jump on a count, so a program that
        ; wants "eight times" has to either write the eight times out
        ; or have the host reload it.
        ;
        ; Eight bits cost 8 x 5 = 40 instruction slots, and the whole
        ; program -- start bit, eight bits, stop bit, frame gap -- is
        ; 51 slots against the engine's 64.  It fits.
        ;
        ; (The first version wrote the OUT once and then eight groups
        ; of "delay / pop / pop", so the program shifted the byte eight
        ; times but only ever put ONE bit on the wire -- and the
        ; receiver read that bit eight times.)
        ;
        ; ONE OUT PER BIT, and the OUT has to be inside each group.
        ;
        ; The byte is in the OSR.  OUT drives the OSR's bit 0 onto the
        ; wire and shifts the OSR LEFT, so the wire carries bit 0
        ; first -- which is what a UART sends.  The OSR therefore holds
        ; the byte REVERSED, and the host puts it there.
        ;
        ; (programs/uart_tx.asm is NOT reversed -- it shifts with POPs
        ; rather than driving with OUT.  The convention is per-program.)
        ;
        ; TWO POPS PER BIT, for the reason the UART program explains:
        ; the OUT's left shift has to be undone and then a right shift
        ; has to happen, so that one bit reaches the wire per
        ; iteration.
        out TX0                  ; the next bit on the wire
        delay uart_bit_period
        pop
        pop
        out TX0                  ; the next bit on the wire
        delay uart_bit_period
        pop
        pop
        out TX0                  ; the next bit on the wire
        delay uart_bit_period
        pop
        pop
        out TX0                  ; the next bit on the wire
        delay uart_bit_period
        pop
        pop
        out TX0                  ; the next bit on the wire
        delay uart_bit_period
        pop
        pop
        out TX0                  ; the next bit on the wire
        delay uart_bit_period
        pop
        pop
        out TX0                  ; the next bit on the wire
        delay uart_bit_period
        pop
        pop
        out TX0                  ; the next bit on the wire
        delay uart_bit_period
        pop
        pop
        ; The stop bit, then the frame gap -- three delays, because the
        ; gap does not fit in one.
        side TX0, 1
        delay uart_bit_period
        delay modbus_gap_third
        delay modbus_gap_third
        delay modbus_gap_third

        jmp modbus_frame
