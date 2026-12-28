; ===========================================================================
; progB.asm — program B of the two-program property test.
;
; WHAT THIS IS
;   The B half of the pair.  It is IDENTICAL to progA.asm except that
;   the two delay fields are swapped:
;
;     progA:  low for 3 cycles, high for 7
;     progB:  low for 7 cycles, high for 3
;
;   Same side-set, same loop, same pin, same jump.  Only the delays
;   differ.
;
;   WHY THE DELAYS AND NOT THE SIDESET
;   A program that drove a different pin, or a different level, would
;   be a different program in more ways than one, and a chip that
;   ignored the delay field would still pass.  Swapping only the delays
;   isolates the field under test: if the chip ran the same waveform for
;   both programs, it was not counting cycles -- and the delay counter
;   is what makes the chip able to speak a baud rate at all.
;
;   The expected result: the two programs produce DIFFERENT DUTY CYCLES
;   on protocol pin 0.  Program A's pin is high 7 cycles out of 10;
;   program B's is high 3 out of 10.  The JTAG sampler measures the
;   high fraction directly.
; ===========================================================================

        .org 0

loop:   side TX0, 0          ; drive TX0 low, side-set on pin 0
        delay 7               ; hold it for 7 cycles
        side TX0, 1          ; drive TX0 high
        delay 3              ; hold it for 3 cycles
        jmp loop              ; and do it again
