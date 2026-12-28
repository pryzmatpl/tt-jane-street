; ===========================================================================
; progA.asm — program A of the two-program property test.
;
; WHAT THIS IS
;   The Jane Street design's central claim is that the PROTOCOL LIVES IN
;   THE PROGRAM, not in the silicon.  If the chip ran a hardwired
;   waveform regardless of what was loaded into it, the design would be
;   pointless.
;
;   So the property test loads TWO programs that differ ONLY in their
;   delay fields -- the same side-set, the same loop, the same pin --
;   and checks that they produce TWO DIFFERENT WIRE WAVEFORMS.
;
;   Program A holds the pin low for 3 cycles and high for 7.
;   Program B holds it low for 7 and high for 3.
;
;   The delays are in clock cycles, so the waveform's PERIOD differs:
;   A's period is 3+7 = 10 cycles, B's is 7+3 = 10 cycles.  The period
;   is the same; the DUTY CYCLE is not.  The duty cycle is what the
;   JTAG sampler measures: it counts how many samples see the pin high
;   out of the samples it took.
;
;   The chip is the tape-out's own, so the pin is the bidirectional
;   protocol bus pin 0 -- the one a one-wire protocol would use, and
;   the first one in the pin map.
;
;   This file is the A half of the pair.  progB.asm is the same program
;   with the two delays swapped.
; ===========================================================================

        .org 0

loop:   side TX0, 0          ; drive TX0 low, side-set on pin 0
        delay 3               ; hold it for 3 cycles
        side TX0, 1          ; drive TX0 high
        delay 7              ; hold it for 7 cycles
        jmp loop              ; and do it again
