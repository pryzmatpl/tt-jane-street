; A demonstration program.
;
; It drives pin 0 low for 4 cycles, then high for 8 cycles, and loops.
; That is not a protocol -- it is the smallest thing that exercises the
; engine's side-set, its delay counter and its jump.

        .org 0

loop:   side TX0, 0          ; drive TX0 low, side-set on pin 0
        delay 3               ; hold it for 3 cycles
        side TX0, 1          ; drive TX0 high
        delay 7               ; hold it for 7 cycles
        jmp loop              ; and do it again
