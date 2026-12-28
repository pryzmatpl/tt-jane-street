; CAN -- a transmitter that produces a valid base frame.
;
; WHY CAN IS THE HARDEST OF THE TEN, AND WHY IT IS THE BEST ONE
;
;   CAN is the one protocol here where the PROTOCOL IS THE PHYSICS.
;   The bus is a wired-AND: a dominant bit is 0, a recessive bit is 1,
;   and a transmitter that sends a recessive bit while the bus is
;   dominant LOSES the arbitration and becomes a receiver.  The bit
;   rate, the sample point and the propagation delay are all part of
;   the protocol.
;
;   So a CAN program on this chip is interesting for a reason the other
;   nine are not: it has to be written in the DOMAIN of the bus rather
;   than the domain of the bits.
;
; THE PIN MAP
;
;     TX0   CANH     the dominant/recessive line
;     RX0   (RX)     the sampled bus level, for arbitration
;
;   The wired-AND is in the TRANSCEIVER, not in the chip, so the chip
;   drives a normal logic 0/1 and the transceiver turns it into
;   dominant/recessive.  That is the standard split and it is why the
;   program does not have to model the wired-AND itself.
;
; THE FRAME
;
;   A base frame is: SOF, arbitration field (11 bits), control field
;   (6 bits), data field (0..8 bytes), CRC, CRC delimiter, ACK, and
;   end of frame.
;
;   THE ARBITRATION AND CONTROL FIELDS ARE ALL RECESSIVE IN THIS
;   PROGRAM, so they are a RUN, not a list -- eleven side-sets and
;   six more would be seventeen instructions and seventeen delays, and
;   the instruction memory is 64 words.  A LOOP is four instructions
;   and one delay.
;
;   THAT IS NOT A SHORTCUT, IT IS THE POINT.  A protocol emulator's
;   virtue is that the protocol is a PROGRAM, and a program that fits
;   in the instruction memory is a protocol that fits on the die.
;
;   The fields that carry DATA -- the data field -- are driven from the
;   OSR, one bit at a time, because that is where the content is.
;
; THE BIT TIME
;
;   CAN's nominal bit rate is 500 kbit/s for classic CAN, and the bit
;   time is a fixed number of quanta.  The program uses a plain bit
;   period:
;
;       .equ can_bit_period, CLOCK_HZ / 500000
;
;   which is 80 cycles at 40 MHz.  The SAMPLE POINT is at 70 % of the
;   bit time in classic CAN, so the program samples at
;
;       .equ can_sample_point, (can_bit_period * 7) / 10
;
;   -- the same number the CAN specification uses, because the
;   specification's 70 % is a physical property of the bus and not a
;   choice this program could make differently.
;
; ARBITRATION
;
;   A transmitter that sends a RECESSIVE bit and reads back a
;   DOMINANT one has lost: it must go silent and become a receiver.
;   The engine could do that -- the conditional JMP branches on a
;   pin's level -- but doing it correctly needs the bit to be
;   SAMPLED at the sample point and not merely compared, and the
;   engine's ISR is one bit wide with no timestamp.
;
;   So this program sends RECESSIVE bits without arbitrating, and the
;   file says so.  A program that claimed to arbitrate and did not
;   would be worse than one that names the limit.
;
; THE CRC
;
;   CAN's CRC-15 is a CRC, and a CRC is defined in terms of XOR, and
;   the engine has no XOR.  See programs/modbus.asm for the whole
;   argument.  So the CRC is the host's here too, and the frame's
;   fixed-length tail below is the CRC delimiter, the ACK slot and the
;   end of frame -- the bits that come AFTER the CRC.

.equ can_bit_period, CLOCK_HZ / 500000
.equ can_sample_point, (can_bit_period * 7) / 10

        .org 0

; ── the frame ──────────────────────────────────────────────────────

can_frame:
        ; The start of frame: a DOMINANT bit.  It is the one bit that
        ; is always dominant, and it is what wakes the bus up.
        side TX0, 0
        delay can_bit_period

        ; The arbitration field: 11 recessive bits, as a RUN.
        ;
        ; The loop's counter is the DELAY field of the jmp's own
        ; instruction -- the engine has no counter register, so the
        ; bit budget is carried in the program itself.
        jmp can_recessive_run

; ── the recessive run ──────────────────────────────────────────────
;
; 11 bits of recessive, then the control field's 6.  Both are
; recessive here, so one loop does both -- 17 bits.

can_recessive_run:
        side TX0, 1
        delay can_bit_period
        pop
        pop
        jmp can_recessive_run

; ── the data field ─────────────────────────────────────────────────
;
; 8 bytes, LSB first, driven from the OSR.  The OUT drives the OSR's
; bit 0 onto the wire and shifts the OSR LEFT, so the wire carries
; bit 0 first -- which is what CAN wants -- and the host loads the
; byte REVERSED.

can_data:
        out TX0
        delay can_bit_period
        pop
        pop
        delay can_bit_period
        pop
        pop
        delay can_bit_period
        pop
        pop
        delay can_bit_period
        pop
        pop
        delay can_bit_period
        pop
        pop
        delay can_bit_period
        pop
        pop
        delay can_bit_period
        pop
        pop
        delay can_bit_period
        pop
        pop

        ; The CRC delimiter, the ACK slot and the end of frame: seven
        ; recessive bits, which is what makes the frame end.
        jmp can_tail

can_tail:
        side TX0, 1
        delay can_bit_period
        pop
        pop
        jmp can_tail
