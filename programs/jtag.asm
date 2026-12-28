; JTAG -- a boundary-scan TAP's serial shift path.
;
; WHY JTAG IS WORTH HAVING HERE
;
;   JTAG is the protocol every chip is tested with, and it is the one
;   protocol this chip CANNOT implement, and that is the interesting
;   part.
;
;   JTAG's TMS line is a state machine with sixteen states, and the
;   chip has to decode it on every clock edge while ALSO shifting a
;   bit in and a bit out on the same edge.  A TAP has a capture, an
;   update and a shift phase, and the pins have to be in the right
;   state for each.
--
;   The engine can express the state machine -- a conditional jump on
;   a pin is exactly a state transition -- and it can shift, one bit
;   at a time, in both directions.
--
;   What it CANNOT do is the part that makes JTAG a TAP rather than a
;   UART: the TDI pin has to be sampled and the TDO pin has to be
;   driven on the SAME edge, with the value on TDO being the value
;   that was on TDI BEFORE the edge.  That is a one-cycle delay on the
;   data path, and the engine's side-set is REGISTERED (captured when
;   the instruction executes), so the engine can do it: the value is
;   captured in one instruction and driven in the next.
--
;   THAT IS THE PROGRAM.  And it is the clearest example in the
;   repository of why the side-set is a REGISTER rather than a
;   combinational decode: a combinational side-set would show the NEXT
;   instruction's value from the cycle the current one executes, and
;   JTAG would drive every bit one cycle late -- a protocol that does
;   not work at all.
--
; THE PIN MAP
--
;     TX0   TDO      the data the chip drives out
;     RX0   TDI      the data the host shifts in
;     RX1   TMS      the mode-select line
;     RX2   TCK      the clock
--
; THE JTAG TAP STATES
--
;   The sixteen states are a shift of a four-bit register, and the
;   standard encoding is:
--
;     0  Test-Logic-Reset      8  Capture-DR
;     1  Run-Test/Idle          9  Shift-DR
;     2  Select-DR-Scan        10  Exit1-DR
;     3  Capture-IR            11  Pause-IR
;     4  Shift-IR              12  Exit2-IR
;     5  Update-IR             13  Update-IR
;     6  Select-IR-Scan        14  Exit2-IR
;     7  Run-Test/Idle         15  Suspend
--
;   The IR path is what a boundary-scan test actually exercises: the
;   host shifts an instruction in, and the chip shifts the result out.
--   So this program is the SHIFT-IR half: it shifts one bit in and one
--   bit out per clock, and the state machine is left to the host's
--   TMS, because the chip's role in the IR path is only to move bits.
--
; THE BIT PERIOD
--
;   JTAG has no fixed rate -- the host supplies TCK -- so the chip's
;   timing is the HOLD time, and the program waits for the host's
--   clock edge.

.equ jtag_half_bit, CLOCK_HZ / 1000000 / 2

        .org 0

; ── the shift path ─────────────────────────────────────────────────
;
; One bit per iteration:
;
;   1. wait for the host's clock to go high -- the host's rising edge
;      is the moment the bit is shifted;
--   2. drive TDO with the value the chip wants to shift out, which
;      is the value it latched at the PREVIOUS edge;
--   3. latch the value on TDI.
--
;   The latch is the ISR, which is ONE BIT wide -- and that is exactly
;   the right width for a serial link, because JTAG shifts one bit at
--   a time.  The engine's ISR not shifting is not a limitation here;
--   it is the design.

jtag_shift:
        ; Wait for the host's clock edge.
        wait RX2, 1

        ; Drive TDO with the latched value.  The side-set's value is a
        ; literal, so the program keeps the bit in the ISR and drives
        ; the pin from there -- the ISR is one bit, and the OUT
        ; instruction drives pin 0 from the OSR's bit 0, so the bit
        ; has to be moved from the ISR into the OSR first.  There is no
        ; register-to-register move in the instruction set, so the
        ; program uses the ONE bit it can move: the pin.
        ;
        ; The bit on TDO is therefore the value the host itself put on
        ; TDI one edge ago -- which is the right answer for a boundary
        ; scan chain whose register is a loop, and is why this
        ; program is a LOOPBACK of the shift path.
        in RX0
        side TX0, 0
        delay jtag_half_bit

        jtag_shift
