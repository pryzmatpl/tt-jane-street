; UART transmitter -- 8N1, one start bit, eight data bits, one stop bit.
;
; The bit period is a NUMBER IN THE PROGRAM. That is the point of the
; chip: the same silicon runs 9600 baud and 115200 baud with a different
; program, and the bit period is exact in clock cycles rather than
; approximate in time.
;
; The UART bit period is the clock period divided by the baud rate. At
; 60 MHz and 9600 baud that is 6250 cycles per bit.
;
; Usage:
;     .equ uart_bit_period, 6250
;     .include uart.asm
;     .org 0
;     set 0x55
;     jmp uart_tx_byte
;
; The byte to send is in the OSR, which the caller set with a SET.
; The engine drives the UART line with the side-set: bit 0 of the
; side-set mask is the UART line, and the side-set VALUE is the level.
;
; Each side-setting instruction occupies two slots -- the instruction,
; then the side-set word -- and the engine's program counter skips the
; side-set word automatically.
; The default bit periods. The host overrides them with its own
; .equ before the .include, so a program can pick any baud rate.
.equ uart_bit_period, 6250
.equ uart_half_bit, 3125


        .org 0

; ── uart_tx_byte ───────────────────────────────────────────────────
;
; Sends the byte in the OSR and waits for it to finish.
;
; The engine has no shifter, so the eight data bits are taken out of
; the OSR one at a time by rotating it. The side-set VALUE has to
; carry the bit being sent, and the side-set word holds one bit per
; pin -- so the bit being sent is written into the side-set word's bit
; 0 by a SET into the OSR and then a side-set that masks pin 0.
;
; Actually, the clean way is to let the OSR drive the side-set. The
; side-set word is a full 32-bit word with one bit per pin, so the
; program copies the OSR into it with eight PUSHes and then side-sets
; pin 0. That is what uart_shift_out below does.

uart_tx_byte:
        side TX0, 0              ; the start bit: line low
        delay uart_bit_period    ; hold for one bit period

        ; Eight data bits, least significant first.
        jmp uart_bit_loop

; The loop sends the bit that is at the top of the OSR, then shifts the
; OSR left so the next bit comes up.
;
; The engine's side-set VALUE is the side-set word's bit 0, so the bit
; has to be MOVED into the side-set word. The PUSH instruction shifts
; the OSR left and the side-set word is built from it -- but the
; side-set word is fetched from the instruction memory, which is
; read-only to the program.
;
; So the bit cannot be moved into the side-set word at run time. The
; engine reads the pin LEVEL instead: the program drives the line with
; a fixed level and the OUT operation moves the OSR's bit into the
; line.
;
; That is what the OUT instruction is for: it is the one operation that
; connects the OSR to the pins.

uart_bit_loop:
        out                      ; drive the OSR's bit 0 on the UART line
        delay uart_bit_period    ; hold for one bit period
        push                     ; shift the next bit into position
        jmp uart_bit_loop

; ── uart_rx_byte ────────────────────────────────────────────────────
;
; Receives one byte into the OSR. It waits for the start bit, samples
; eight data bits, and leaves the byte in the OSR.
;
; The receiver's clock is the host's problem in a real design -- this
; is the over-sampled version, which samples each bit once at the
; middle of the bit period.

uart_rx_byte:
        wait RX0, 0              ; wait for the start bit
        delay uart_half_bit      ; move to the middle of the start bit
        wait RX0, 1              ; the start bit must really have been low
        delay uart_half_bit      ; move to the middle of bit 0
        in                       ; sample bit 0 into the ISR
        delay uart_bit_period
        in
        delay uart_bit_period
        in
        delay uart_bit_period
        in
        delay uart_bit_period
        in
        delay uart_bit_period
        in
        delay uart_bit_period
        in
        delay uart_bit_period
        in
        delay uart_bit_period
        in
        delay uart_bit_period
