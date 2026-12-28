; PWM -- a pulse-width modulator on one pin.
;
; WHY PWM IS WORTH HAVING HERE
;
;   PWM is the one protocol here with NO framing, NO clock and NO
;   reply.  It is a single pin whose duty cycle carries a number.
--   And it is the one a programmable protocol chip is most obviously
--   good for: the SAME silicon runs a 1 % duty cycle and a 99 % one
--   by changing a number in a program, and the number is a COUNT of
--   CYCLES, not a time -- so it is exact at any clock rate.
--
;   That is the chip's central claim in its purest form: the protocol
--   is a number in the program, and the silicon does not know what
--   the number means.
--
; THE PIN MAP
--
;     TX0   PWM     the output
--
; THE PERIOD
--
;     .equ pwm_period, CLOCK_HZ / 1000
--
;   1 kHz, so the period is 40 000 cycles at 40 MHz.
--
;   The DUTY is the count of cycles the pin is high, and the program's
;   HIGH and LOW paths take a different number of cycles -- so the
--   duty is a PROGRAM CONSTANT, and changing it changes the waveform
--   without touching the period.
--
;   THE TWO HALVES MUST SUM TO THE PERIOD, or the waveform's period
;   drifts and the duty is not what the program says.  The constants
--   are derived so the sum IS the period, and
--   test/test_protocols.py asserts it.

.equ pwm_period, CLOCK_HZ / 1000
.equ pwm_high, pwm_period / 4

        .org 0

; ── the pulse ──────────────────────────────────────────────────────

pwm_pulse:
        side TX0, 1              ; high
        delay pwm_high
        side TX0, 0              ; low
        delay pwm_period - pwm_high
        jmp pwm_pulse
