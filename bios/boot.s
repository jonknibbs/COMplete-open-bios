; The default vectors and bank bytes, and the default handlers. Power-on itself is in
; power.s (kernel bank 3).

; The default vectors and bank bytes (spec 1.4).
set_vectors:
        movw rr0, #irq_ignore
        movw rr2, #VEC_UART
        mov r4, #8
.vec:   mov (rr2)+, r0
        mov (rr2)+, r1
        dbnz r4, .vec
        movw rr0, #systick
        movw VEC_TIMER1, rr0
        movw rr0, #clock_irq
        movw VEC_CLOCK, rr0
        movw rr0, #uart_irq
        movw VEC_UART, rr0
set_banks:
        mov r0, #KERNEL_BANK
        mov BANK_UART, r0
        mov BANK_TIMER1, r0
        mov BANK_PIO, r0
        mov BANK_TIMER0, r0
        mov BANK_CLOCK, r0
        mov BANK_EXT, r0
        mov BANK_WDT, r0
        mov r0, #3
        mov BANK_NMI, r0
        ret
