; Manchester encoding -- biphase, and the reason it is on this chip.
;
; WHY MANCHESTER IS THE MOST REVEALING OF THE TEN
;
;   Every other protocol here says something about TIMING: a bit is
;   this long, a frame is this long, a gap is this long.  Manchester
;   encoding says something about LEVELS instead: there is no "high"
;   and no "low" in the data at all.  Every bit is a TRANSITION, and
;   the direction of the transition is the bit.
--
;     a 1 is a HIGH-to-LOW transition in the middle of the bit
;     a 0 is a LOW-to-HIGH transition in the middle of the bit
--
;   So a Manchester bit is HALF a bit period of one level followed by
;   HALF a bit period of the other.  The clock is IN the data.
--
;   AND THAT IS EXACTLY WHAT THE CHIP'S SIDESET IS FOR.  A level that
;   changes in the middle of a bit time is a side-set with a literal
;   value, and the two halves of the bit are two side-set instructions.
--   There is no clock to generate, because the clock IS the data.
--
;   This is the clearest case in the repository of the chip's central
--   claim: a protocol that does not exist in the silicon becomes two
--   instructions and a delay.
--
; THE PIN MAP
--
;     TX0   MANCHESTER   the single line
--
; THE BIT PERIOD
--
;     .equ manchester_bit_period, CLOCK_HZ / 1000000
--
;   At 1 MHz the bit is 40 cycles and each half is 20.
--
;   AND THE TWO HALVES MUST BE EQUAL, or the receiver's transitions
;   land in the wrong place and it reads garbage.  That is the same
--   parity problem programs/spi_pair.asm has to solve, and it is
--   solved the same way: the half-period is DERIVED from the bit
--   period, and the program is measured.

.equ manchester_bit_period, CLOCK_HZ / 1000000
;   THE TWO PHASES OF A MANCHESTER BIT ARE NOT THE SAME LENGTH AS
;   WRITTEN, because the loop's instructions sit inside the bit:
;
;       side TX0, 1   1 cycle
;       delay N       N + 1 cycles
;       side TX0, 0   1 cycle
;       delay M       M + 1 cycles
;       jmp           1 cycle
;
;   -> the first phase lasts N + 2 cycles and the second lasts M + 3,
;      and the bit period is N + M + 5.
;
;   For the phases to be EQUAL -- which they must be, or the
;   receiver's mid-bit search lands in the wrong place -- N + 2 must
;   equal M + 3, so N = M + 1.  With a 40-cycle bit that is N = 18 and
;   M = 17, and both phases are 20 cycles.
;
;   The first version used ONE constant for both delays, which made
;   the phases 20 and 19 cycles: the transitions drifted by a cycle
;   per bit and the waveform's period was not the bit period.
;
;   (The period is 2 * half + 6, and test/test_protocol_examples.py
;   asserts that the transitions are EVENLY spaced, which is the
;   property that actually matters.)

.equ manchester_first, manchester_bit_period / 2 - 2
.equ manchester_second, manchester_bit_period / 2 - 3

        .org 0

; ── a 1: high, then low ───────────────────────────────────────────

manchester_one:
        side TX0, 1              ; the first half: high
        delay manchester_first
        side TX0, 0              ; the second half: low -- the transition
        delay manchester_second
        jmp manchester_one

; ── a 0: low, then high ───────────────────────────────────────────

manchester_zero:
        side TX0, 0              ; the first half: low
        delay manchester_first
        side TX0, 1              ; the second half: high -- the transition
        delay manchester_second
        jmp manchester_zero
