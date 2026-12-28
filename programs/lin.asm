; LIN -- a LIN master, 19200 baud, one frame per host message.
;
; WHY LIN IS WORTH HAVING HERE
;
;   LIN is the cheapest serial bus there is: one wire, a clock the
;   HOST supplies, and a header that tells the slave what to send.
;   It is the opposite of SPI, and the difference is exactly the
;   difference this chip is about.
;
;   In SPI the CHIP generates the clock.  In LIN the HOST generates
;   the clock and the chip is a SLAVE on it.  So a LIN program on
;   this chip cannot be a master at all -- the chip has no way to
;   produce a clock signal the host would accept.
;
;   WHAT THE CHIP CAN DO IS THE OTHER HALF: the LIN SLAVE.  The host
;   sends the header -- a break field, a sync byte 0x55, and a PID --
;   and the chip answers with the DATA bytes, clocked by the host.
;
;   THAT IS THE PROGRAM HERE, and it is a genuinely different shape
;   from the other nine: the program WAITS for the host's clock, and
;   the timing is the host's, not the chip's.
;
; THE PIN MAP
--
;     TX0   LIN TX     the chip's data line
;     RX0   LIN RX     the host's clock, sampled by the chip
;
; THE LIN FRAME
--
;   The host's header is: a break (11 bits of low), a delimiter, the
;   sync byte 0x55, the PID with its two parity bits, and then the
;   host clocks out the data bytes -- eight bits each, MSB first,
;   with one bit time between them.
--
;   The chip answers by DRIVING its data line and letting the host
;   clock it, so the chip's timing comes from the host's edges.
--
;   The engine's WAIT instruction is exactly the instruction this
;   needs: it holds the engine until a pin reaches a level.  So the
;   program waits for the host's clock edge, drives the next bit, and
;   waits again.
--
; THE BIT PERIOD
--
;   LIN's standard rate is 19200 baud, and the host supplies the
;   clock, so the chip's delay is the HALF bit time -- the time it
;   holds each bit while the host clocks it.
--
;       .equ lin_half_bit, CLOCK_HZ / 19200 / 2

.equ lin_bit_period, CLOCK_HZ / 19200
.equ lin_half_bit, lin_bit_period / 2

        .org 0

; ── the slave's answer ─────────────────────────────────────────────
;
; The host's clock arrives on RX0.  The program waits for the clock to
; go high -- the host's rising edge is the point at which the slave
; must have its bit on the line -- and then drives the next bit.

lin_answer:
        ; Wait for the host's clock.  The engine holds here until the
        ; line reaches the level, which is the whole of a clocked
        ; slave.
        wait RX0, 1

        ; Drive the next bit, LSB first out of the OSR.
        out TX0
        delay lin_half_bit
        pop
        pop

        jmp lin_answer
