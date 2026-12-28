; SPI mode-0 master -- the byte in the OSR, verified by decode.
;
; MODE 0: CPOL=0 (clock idles low), CPHA=0 (data sampled on the rising
; edge). The master drives MOSI, clocks SCLK, and can read MISO.
;
; PINS:  SCLK = TX0, MOSI = TX1, CS_N = TX2, MISO = RX0
;
; WHY OUT + POP
;   OUT drives OSR bit 0 and shifts the OSR left; POP shifts it right
;   so the next bit comes down to bit 0. One OUT/POP pair = one bit.
;   (The engine's PUSH shifts left too, so "push" in the original
;   programs moves the wrong way -- this file uses POP.)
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

spi_xfer:
        side CS_N, 0             ; select
        delay spi_half_period

        out TX1                  ; bit 0 on MOSI
        side SCLK, 0             ; clock low (data valid)
        delay spi_half_period
        side SCLK, 1             ; rising edge: slave samples
        delay spi_half_period
        pop

        out TX1                  ; bit 1
        side SCLK, 0
        delay spi_half_period
        side SCLK, 1
        delay spi_half_period
        pop

        out TX1                  ; bit 2
        side SCLK, 0
        delay spi_half_period
        side SCLK, 1
        delay spi_half_period
        pop

        out TX1                  ; bit 3
        side SCLK, 0
        delay spi_half_period
        side SCLK, 1
        delay spi_half_period
        pop

        out TX1                  ; bit 4
        side SCLK, 0
        delay spi_half_period
        side SCLK, 1
        delay spi_half_period
        pop

        out TX1                  ; bit 5
        side SCLK, 0
        delay spi_half_period
        side SCLK, 1
        delay spi_half_period
        pop

        out TX1                  ; bit 6
        side SCLK, 0
        delay spi_half_period
        side SCLK, 1
        delay spi_half_period
        pop

        out TX1                  ; bit 7
        side SCLK, 0
        delay spi_half_period
        side SCLK, 1
        delay spi_half_period
        pop

        side CS_N, 1             ; deselect
        delay spi_half_period
        jmp spi_xfer
