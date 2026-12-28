; I2C master -- standard mode, 100 kHz.
;
; I2C is the protocol that shows off the emulator most, because it is
; the one with the most TIMING in it and the most STATE. A fixed-function
; I2C controller has a state machine and a bit-timing counter baked in.
; Here, the state machine is the program and the bit timing is a
; delay.
;
; The pin map:
;
;     TX0   SCL   the serial clock the chip pulls low
;     TX1   SDA   the serial data the chip drives (open-drain)
;     RX0   SDA_IN  the serial data the chip samples
;
; I2C is open-drain: a device pulls the line LOW and lets it float
; HIGH. So the chip's side-set on SCL and SDA can only ever drive the
; line low; releasing it is the absence of a side-set on that pin.
;
; That is why the "drive high" in this program is really "stop driving"
; The default timings. The host overrides them with its own
; .equ before the .include.
;
; The bit period is DERIVED from CLOCK_HZ, which the assembler reads from
; the chip's own src/config.json. At 40 MHz this is 400 cycles, which is
; 100 kHz I2C -- the standard-mode rate, and the rate the competition's
; FAQ names as a target.
.equ i2c_bit_period, CLOCK_HZ / 100000

: the side-set mask goes to zero for that pin and the line floats up
; through the external pull-up.
;
; Usage:
;     .equ i2c_bit_period, CLOCK_HZ / 100000
;     .include i2c.asm
;     .org 0
;     set 0xA0              ; the device address
;     jmp i2c_start

        .org 0

; ── i2c_start ─────────────────────────────────────────────────────
;
; The START condition: SDA goes low while SCL is high.

i2c_start:
        side TX1, 1            ; release SDA -- it floats high
        side TX0, 1            ; release SCL -- it floats high
        delay i2c_bit_period
        side TX1, 0            ; pull SDA low
        delay i2c_bit_period
        side TX0, 0            ; pull SCL low
        delay i2c_bit_period

; ── i2c_stop ──────────────────────────────────────────────────────
;
; The STOP condition: SCL goes high while SDA is low, then SDA goes
; high.

i2c_stop:
        side TX1, 0            ; SDA stays low
        side TX0, 1            ; release SCL -- it floats high
        delay i2c_bit_period
        side TX1, 1            ; release SDA -- the line goes high
        delay i2c_bit_period
        side TX0, 0            ; pull SCL low again
        delay i2c_bit_period

; ── i2c_write_bit ─────────────────────────────────────────────────
;
; Writes the OSR's bit 0 on SDA and clocks it out.
;
; The data is valid while SCL is low, and the slave samples it on the
; rising edge. So: set SDA, release SCL, pull SCL, and repeat.

i2c_write_bit:
        out TX1                ; put the data bit on SDA
        delay i2c_bit_period
        side TX0, 1            ; release SCL -- the slave samples here
        delay i2c_bit_period
        side TX0, 0            ; pull SCL low again
        delay i2c_bit_period
        push                   ; shift the next bit into place
        jmp i2c_write_bit

; ── i2c_read_bit ──────────────────────────────────────────────────
;
; Reads one bit from SDA. The chip releases SDA and lets the slave
; drive it, then samples it while SCL is high.

i2c_read_bit:
        side TX1, 1            ; release SDA -- the slave drives it
        delay i2c_bit_period
        side TX0, 1            ; release SCL -- the slave samples here
        delay i2c_bit_period
        in                     ; sample SDA into the ISR
        side TX0, 0            ; pull SCL low again
        delay i2c_bit_period
        jmp i2c_read_bit
