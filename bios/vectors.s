; The kernel's fixed entry points (spec 1.8), where the internal ROM sends each interrupt and,
; at reset, the start; and the interrupt stubs behind them.
;
; Interrupts go through the RAM vectors at 0100-010F with the bank byte for each mapped at MMU2
; (spec 1.4). Timer1's handler is jumped to on register bank 38 and ends with `jmp 2142`; the
; others are called on the interrupted code's registers and end with `ret`.

        .org $202F
        .db "Tiger DMG"         ; the console's internal ROM checks for it (spec 1.8); never shown

        .org $2039
k_timer0:
        jmp irq_timer0
k_ext:  jmp irq_ext
k_uart: jmp irq_uart
k_lcd:  iret
        nop
        nop
k_timer1:
        jmp irq_timer1
k_clock:
        jmp irq_clock
k_pio:  jmp irq_pio
k_wdt:  jmp irq_wdt
k_nmi:  jmp irq_nmi
k_start:
        jmp boot

; Timer1: the handler runs on register bank 38 with the bank in 00A6 at MMU2, and ends with
; `jmp 2142`, which puts MMU2 (kept in that bank's r14) and PS0 (kept in 00A4) back. Its cost with
; the internal ROM's jump to 2045 is spec 6's per-interrupt cost (the sample player's 87).
irq_timer1:
        mov SAVED_PS0, PS0
        mov PS0, #TICK_PS0
        mov r14, MMU2
        mov MMU2, BANK_TIMER1
        jmp @VEC_TIMER1

; The other routed sources: call the handler with its bank at MMU2, then put MMU2 back.
        .macro called vector, bankbyte
        push MMU2
        mov MMU2, \bankbyte
        pushw rr0
        movw rr0, \vector
        call rr0
        popw rr0
        pop MMU2
        iret
        .endm

irq_clock:
        called VEC_CLOCK, BANK_CLOCK
irq_uart:
        called VEC_UART, BANK_UART
irq_timer0:
        called VEC_TIMER0, BANK_TIMER0
irq_pio:
        called VEC_PIO, BANK_PIO
irq_ext:
        called VEC_EXT, BANK_EXT
irq_wdt:
        called VEC_WDT, BANK_WDT
irq_nmi:
        called VEC_NMI, BANK_NMI
