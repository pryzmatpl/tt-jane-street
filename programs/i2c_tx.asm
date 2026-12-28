; I2C master -- START, then one byte, MSB first.
;
; PINS:  SCL = TX0, SDA = TX1 (open-drain: the chip drives LOW and
;        releases the line high; the pull-up is on the board).
;
; THE RTL'S OUT + POP
;   OUT drives OSR bit 0 and shifts left; POP brings the next bit
;   down. So "out TX1 ; ... ; pop" per bit, eight times, sends the
;   byte MSB-first if the byte was loaded reversed by the host.
;
; START: SDA falls while SCL is high. STOP: SDA rises while SCL is
; high. Both are four instructions in this ISA because the side-set
; holds the line level for the delay.
;
; The bit period is a number in the program:
;   .equ i2c_bit_period, CLOCK_HZ / 100000   ; 100 kHz
;
; The period is DERIVED from CLOCK_HZ, which the assembler reads from
; the chip's own src/config.json.
;
; This file is the START+ADDRESS/DATA transmitter. The ACK clock is
; the ninth clock: the engine releases SDA and samples it with IN
; (ISR <- the pin level) -- see i2c_ack below.

.equ i2c_bit_period, CLOCK_HZ / 100000
.equ i2c_half_bit, i2c_bit_period / 2

        .org 0

i2c_start:
        side SDA, 1              ; release SDA -> high
        side SCL, 1              ; release SCL -> high
        delay i2c_half_bit
        side SDA, 0              ; START: SDA falls while SCL is high
        delay i2c_half_bit
        side SCL, 0              ; SCL low: start the first bit

i2c_byte:
        out SDA                  ; bit 0 (the byte is loaded MSB-first)
        delay i2c_half_bit
        side SCL, 1              ; clock high: slave samples
        delay i2c_half_bit
        side SCL, 0              ; clock low
        pop
        out SDA                  ; bit 1
        delay i2c_half_bit
        side SCL, 1
        delay i2c_half_bit
        side SCL, 0
        pop
        out SDA                  ; bit 2
        delay i2c_half_bit
        side SCL, 1
        delay i2c_half_bit
        side SCL, 0
        pop
        out SDA                  ; bit 3
        delay i2c_half_bit
        side SCL, 1
        delay i2c_half_bit
        side SCL, 0
        pop
        out SDA                  ; bit 4
        delay i2c_half_bit
        side SCL, 1
        delay i2c_half_bit
        side SCL, 0
        pop
        out SDA                  ; bit 5
        delay i2c_half_bit
        side SCL, 1
        delay i2c_half_bit
        side SCL, 0
        pop
        out SDA                  ; bit 6
        delay i2c_half_bit
        side SCL, 1
        delay i2c_half_bit
        side SCL, 0
        pop
        out SDA                  ; bit 7
        delay i2c_half_bit
        side SCL, 1
        delay i2c_half_bit
        side SCL, 0

i2c_ack:
        side SDA, 1              ; release SDA for the slave's ACK
        delay i2c_half_bit
        side SCL, 1              ; ACK clock
        delay i2c_half_bit
        in RX0                   ; sample SDA into the ISR
        side SCL, 0

i2c_stop:
        side SDA, 0              ; pull SDA low
        delay i2c_half_bit
        side SCL, 1              ; release SCL (high)
        delay i2c_half_bit
        side SDA, 1              ; STOP: SDA rises while SCL is high
        delay i2c_half_bit
        jmp i2c_start
