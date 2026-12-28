; SPI mode-0, driven by TWO ENGINES: one for the data, one for the clock.
;
; THIS IS THE PAIRING THAT MAKES SPI WORK ON THIS CHIP.
;
; The engine's OUT instruction can put a data bit on PIN 0 and on no
; other pin (src/pio.sv writes the level into side-set bit 0 only),
; and a SIDE-SET replaces the whole side-set -- mask and value -- so
; one engine cannot hold a data line and a clock line with independent
; levels at the same time.
;
; The engine bank ORs the four engines' side-sets onto the shared pin
; bus, so two engines CAN: engine 0 drives the data line and engine 1
; drives the clock line, and the chip carries both.
;
; So a SPI program is two halves:
;
;   engine 0   the DATA half -- spi_data below
;   engine 1   the CLOCK half -- spi_clock below
;
; and the host loads each half into its engine and enables both.
;
; THE TWO HALVES MUST HAVE THE SAME PERIOD, AND GETTING THAT RIGHT
; IS THE PART THAT IS EASY TO GET WRONG
;
;   The halves are separate programs, so nothing forces them to agree.
;   If they do not, the data bit slides relative to the clock edge and
;   the slave samples the wrong bit -- with no error anywhere, because
;   every individual instruction worked.
;
;   THE CYCLE COST, measured rather than guessed:
;
;       an instruction      1 cycle
;       delay N             N + 1 cycles
;       a JMP               1 cycle
;
;   So each half's period is (its instruction count) + 2 x (delay + 1):
;
;       DATA : OUT + POP + POP + JMP        = 4 instructions
;       CLOCK: side + side + NOP + JMP       = 4 instructions
;
;   THE CLOCK HALF HAS A NOP IN IT ON PURPOSE.  Without it the clock
;   half would be one instruction shorter than the data half, and the
;   two periods would have DIFFERENT PARITY -- one always odd, the
;   other always even -- so they could never be made equal by any
;   choice of delay.  The NOP is one cycle of nothing, spent to make
;   the two halves the same shape.
;
;       DATA  = 4 + 2(d + 1) = 2d + 6
;       CLOCK = 4 + 2(c + 1) = 2c + 6
;
;   and with d = c = (bit_period - 6) / 2 both halves take exactly one
;   bit period.  At 1 MHz on the 40 MHz chip that is 40 cycles.
;
;   The delay is DERIVED, not written down, and
;   tools/tune_pair.py MEASURES both halves' periods and the phase
;   between the data change and the clock edge, so an edit that
;   changes one half's instruction count cannot silently
;   desynchronise them.
;
;   THE PHASE.  The clock half starts each bit period by driving the
;   clock LOW, and raises it HALF A PERIOD LATER.  The data half
;   changes MOSI at the START of the bit period.  So the data has been
;   stable for half a period when the rising edge arrives -- which is
;   what mode 0 requires, because the slave samples MOSI on the
;   rising edge.
;
;   Getting this backwards is invisible on a bench that samples at the
;   edge, and fatal on a bus that samples the data with a hold time.
;
; THE BIT PERIOD is a number in the program:
;   .equ spi_bit_period, CLOCK_HZ / 1000000   ; 1 MHz
;
; The period is DERIVED from CLOCK_HZ, which the assembler reads from
; the chip's own src/config.json.

.equ spi_bit_period, CLOCK_HZ / 1000000
.equ spi_half_delay, (spi_bit_period - 6) / 2

        .org 0

; ── engine 0: the DATA half ───────────────────────────────────────

spi_data:
        out TX0                  ; bit 0 on MOSI -- and the OSR shifts left
        delay spi_half_delay     ; settle before the edge
        pop                      ; bring the next bit down
        pop                      ; and again: ONE pop is not enough
        delay spi_half_delay
        jmp spi_data

; ── engine 1: the CLOCK half ───────────────────────────────────────
;
; Mode 0: idle low, and a rising edge every bit period.
;
; The NOP is there to match the data half's instruction count.  See
; the header for why that matters.

spi_clock:
        side SCLK, 0             ; clock low
        delay spi_half_delay
        side SCLK, 1             ; THE RISING EDGE -- half a period in
        delay spi_half_delay
        nop                      ; the parity NOP -- one cycle of nothing
        jmp spi_clock

; ── the host's map of the two halves ───────────────────────────────
;
; The addresses are here so the host does not have to count words.

.equ spi_data_addr, 0
.equ spi_clock_addr, spi_data_addr + 9
