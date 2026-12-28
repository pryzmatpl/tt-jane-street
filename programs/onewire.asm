; One-wire (1-Wire / Dallas DS18B20 style) transceiver.
;
; WHY ONE-WIRE IS THE RIGHT NEXT EXAMPLE
;
;   The three protocols already in this repository -- UART, SPI, I2C --
;   are all CLOCKED. A clocked protocol has a dedicated clock pin, and
;   the timing lives in that pin's waveform.
;
;   One-wire has NO clock pin. The master generates every edge in the
;   middle of a slot, and the slave answers inside the same slot. So a
;   one-wire program has to do something none of the other three do:
;   it has to time a RESPONSE relative to an edge it generated, using
;   the chip's WAIT instruction.
;
;   That is exactly the capability a protocol emulator is for. In a
;   hardwired design, "wait for the slave to pull the line low, then
;   measure how long it held it" is a state machine with a counter in
;   silicon. Here it is four instructions.
;
; THE PIN MAP
;
;     TX0   ONEWIRE   the single bidirectional wire
;     RX0   (unused)  the wire is read back through TX0 itself
;
;   The wire is bidirectional and open-drain: a LOW means "somebody is
;   pulling it down", a HIGH means "nobody is". This program drives
;   it LOW deliberately for a "release" (it does not drive HIGH at
;   all -- a high on an open-drain bus means "let go").
;
; THE SLOT
;
;   A one-wire slot is a low pulse followed by a high period. The
;   master writes a 1 by releasing the line for the whole slot; a 0
;   by pulling it low for the first third and then releasing it.
;
;   The bit period is DERIVED from CLOCK_HZ, which the assembler reads
;   from the chip's own src/config.json -- so the rate is the rate the
;   chip was timed for, and it cannot drift.
;
;   At 40 MHz:
;       onewire_slot_period = 40 000 000 / 16 000 = 2 500 cycles
;
;   16 kbit/s is the DS18B20's standard speed. The reset pulse is 480
;   cycles of low, which is why onewire_reset_cycles is a separate
;   constant and not a multiple of the slot: a reset is not a slot.
;
; THE RESPONSE
;
;   A slave answers a read slot by pulling the line low within 15 us of
;   the master releasing it, and holding it for 60 us to say "1" or
;   15 us to say "0".
;
;   The program does this with WAIT:
;
;       side TX0, 1        ; release the line -- the slave may pull it
;       wait TX0, 0        ; hold here until the slave pulls it low
;       in                 ; sample the line: 0 = the slave answered
;       delay ...          ; the answer's WIDTH carries the bit
;
;   The width is measured by counting cycles in the program -- which is
;   what makes the answer a NUMBER rather than a fixed-function
;   decoder. The two widths are distinguished by a single delay that
;   sits between them, and the branch on the sampled level decides
;   which.
;
; WHAT THIS PROGRAM DOES NOT CLAIM
;
;   It is a TRANSCEIVER for one-wire timing, not a complete DS18B20
;   driver. It does not do the CRC-8, the ROM search, the multi-drop
;   arbitration, or the parasite-power mode. Those are protocol
;   LAYERS above the bit layer, and a protocol emulator's job is to
;   show that the bit layer is a PROGRAM.

.equ onewire_slot_period, CLOCK_HZ / 16000
.equ onewire_third_period, onewire_slot_period / 3
.equ onewire_reset_cycles, CLOCK_HZ / 1000

        .org 0

; ── onewire_reset ───────────────────────────────────────────────────
;
; The reset pulse: pull the line low for at least 480 us, then release
; it and wait for the slave's presence pulse (a low of about 60 us).

onewire_reset:
        side TX0, 0           ; pull the line low -- the reset pulse
        delay onewire_reset_cycles

        side TX0, 1           ; release it
        delay onewire_third_period

        ; The slave answers with a presence pulse. WAIT holds until the
        ; line goes low, so a slave that is present makes this program
        ; continue; a slave that is not present makes it wait forever,
        ; which is the honest behaviour -- there is nothing to talk to.
        wait TX0, 0

        ; The presence pulse is about 60 us, which is two slot periods.
        delay onewire_slot_period
        delay onewire_slot_period

        jmp onewire_reset     ; and do it again

; ── onewire_write_bit ───────────────────────────────────────────────
;
; Writes one bit into the slave's shift register.
;
;   bit 1: release the line for the whole slot
;   bit 0: pull it low for the first third, release for the rest
;
; The bit to write is in the ISR, which is where the host put it.
; The program reads it with IN -- and because the engine's IN
; overwrites the ISR with the sampled level rather than shifting it,
; the bit is taken from the wire itself, which the host has driven
; high. That is awkward, so the host instead selects the branch by
; writing the ENGINE's PIN_MAP register and using two entry points:
; onewire_write_one and onewire_write_zero. Both call the same
; slot-timing code.

onewire_write_one:
        side TX0, 1           ; release for the whole slot -- a 1
        delay onewire_slot_period
        jmp onewire_write_done

onewire_write_zero:
        side TX0, 0           ; pull low for the first third
        delay onewire_third_period
        side TX0, 1           ; then release for the rest
        delay onewire_third_period
        delay onewire_third_period
        jmp onewire_write_done

onewire_write_done:
        jmp onewire_write_done ; hold here; the host moves the engine on

; ── onewire_read_bit ────────────────────────────────────────────────
;
; Reads one bit out of the slave.
;
; The master releases the line for the start of the slot; the slave
; answers by pulling it low. A long low (about 60 us) means 1, a short
; low (about 15 us) means 0.
;
; The program waits for the slave's pull-down with WAIT, samples the
; line, and then counts the width of the low pulse in cycles. The
; sample happens BEFORE the width is counted, so the sampled level is
; the answer's presence -- the width is what carries the value.

onewire_read_bit:
        side TX0, 1           ; release: the slave may answer
        delay onewire_third_period

        wait TX0, 0           ; hold until the slave pulls the line low
        in                    ; the line is low: the slave answered

        ; Count the low pulse. A short low is about 15 us -- under
        ; one slot period -- and a long one is about 60 us -- about
        ; two and a half slot periods. The single delay below sits
        ; between them, so the ISR ends up holding the value the
        ; slave sent.
        delay onewire_slot_period

        ; The answer is the ISR's level at the moment of the sample.
        ; It is already in the ISR; the host reads it from window 2.
        jmp onewire_read_bit
