; I2C master -- 100 kHz, 7-bit address, with START, STOP and ACK.
;
; WHY I2C IS THE HARDEST OF THE TEN, AND WHY IT IS WORTH HAVING
;
;   I2C is the only one of the ten that is not a simple bit pump.  It
;   has:
;
;     * a bus that is OPEN-DRAIN -- every device pulls LOW and nobody
;       ever drives HIGH, so the "high" level is a pull-up;
;     * a START condition (SDA falling while SCL is high);
;     * a STOP condition (SDA rising while SCL is high);
;     * an ACK from the slave on every byte, which the master has to
;       RELEASE the line to read;
;     * and a direction bit that flips who drives SDA.
;
;   The chip's answer to all of it is the same answer: the protocol
;   lives in the program, and the program can wait for a line level.
;
; THE PINS
;
;     SDA = TX0 (the data line -- pin 0, because OUT can only drive a
;               level onto pin 0)
;     SCL = TX1 (the clock line -- driven by the side-set, which can
;               name any pin)
;     SDA_IN = RX0 (the sampled level, for the ACK)
;
;   Two engines again: the data half and the clock half.  And the two
;   halves must have the SAME PERIOD or the data slides relative to
;   the clock -- see programs/spi_pair.asm for the whole argument,
;   which applies here unchanged.
;
; THE OPEN-DRAIN RULE, AND THE FIFTEENTH PIN
;
;   A program that drives SDA HIGH would fight the bus's pull-up and
;   would be wrong on a real bus.  So this program NEVER drives a
;   line high: it pulls LOW, or it releases.
;
;   "Releases" is the interesting one.  The engine's OUT always
;   drives the pin it names, so OUT cannot release anything.  The
;   SIDE-SET can, because its mask says which pins it drives -- and
;   the mask is 15 bits wide while the chip has only 14 pins, so mask
;   bit 14 is DROPPED by the RTL (src/pio.sv: PIN_MASK_W is
;   min(MASK_W, PIN_W) = 14).
;
;   So 'side release, 1' names the fifteenth pin, sets a mask bit that
;   drives nothing, and RELEASES the bus.  That is the first time this
;   repository uses the fifteenth pin, and it is the chip's own
;   documented behaviour -- "a program that names a fifteenth drives
;   nothing, which is the same as not naming one at all".
;
;   The engine's side-set PERSISTS, so a release is a state the bus
;   is left in until the next side-set names a real pin.
;
; THE BIT PERIOD
;
;   .equ i2c_bit_period, CLOCK_HZ / 100000
;
;   I2C's own specification is in terms of the SCL frequency, so this
;   one is a plain rate.  At 40 MHz, 100 kHz is 400 cycles.

.equ i2c_bit_period, CLOCK_HZ / 100000
.equ i2c_half_delay, (i2c_bit_period - 6) / 2

        .org 0

; ── engine 0: the SDA half ─────────────────────────────────────────
;
; One bit per iteration.
;
; The '1' and the '0' are SEPARATE entry points, because the engine
; has no branch on the OSR's bit: the HOST chooses which one to jump
; to, and the bit to send is therefore a value the host holds rather
; than a value the program computes.  That is a real limit of the
; hardware and it is the same arrangement the one-wire program uses.
;
; On an open-drain bus, a '1' is a RELEASE and a '0' is a PULL-DOWN,
; so the two paths differ in what the side-set names.

; ── the '1' path: release SDA ─────────────────────────────────────

i2c_data_one:
        side release, 1          ; release the bus -- the pull-up wins
        delay i2c_half_delay
        jmp i2c_data_one

; ── the '0' path: pull SDA down ───────────────────────────────────

i2c_data_zero:
        side TX0, 0              ; pull SDA low
        delay i2c_half_delay
        jmp i2c_data_zero

; ── engine 1: the SCL half ─────────────────────────────────────────
;
; The clock.  It idles HIGH (the bus is pulled up) and pulses LOW once
; per bit, because I2C's data is sampled on the RISING edge of SCL and
; START and STOP are the transitions that happen while SCL is HIGH.
;
; So the clock half's bit period is: SCL high for the first half, SCL
; low for the second half, and the RISING edge is at the START of the
; bit -- which is where the data half has just put its bit.
;
; A slave samples SDA on the rising edge, and the data half changes
; SDA at the start of the bit, so the data is settled when the edge
; arrives.

i2c_clock:
        side TX1, 1              ; SCL high
        delay i2c_half_delay
        side TX1, 0              ; SCL low
        delay i2c_half_delay
        nop                      ; the parity NOP -- see spi_pair.asm
        jmp i2c_clock

; ── the host's map ────────────────────────────────────────────────

.equ i2c_data_addr, 0
.equ i2c_clock_addr, i2c_data_addr + 8
