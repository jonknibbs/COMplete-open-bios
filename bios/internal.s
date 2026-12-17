; Our internal ROM (1000-1FFF), for emulators: the hardware vectors and the reset code. It does
; what the console's internal ROM does as far as the kernel can tell (spec 1.8): it routes each
; interrupt to the kernel's fixed entry point for it, and at reset maps kernel banks 2, 4 and 3
; at MMU1, MMU2 and MMU4, sets SP and SYS, and enters the kernel at 2054. So the same kernel
; runs under either internal ROM, and enters it on the same cycle.

        .org $1000
        .dw irq_return          ; 1000 DMA: only wakes `halt`
        .dw v_timer0            ; 1002
        .dw irq_return          ; 1004
        .dw v_ext               ; 1006
        .dw v_uart              ; 1008
        .dw irq_return          ; 100A
        .dw irq_return          ; 100C
        .dw v_lcd               ; 100E
        .dw irq_return          ; 1010
        .dw v_timer1            ; 1012
        .dw irq_return          ; 1014
        .dw v_clock             ; 1016
        .dw irq_return          ; 1018
        .dw v_pio               ; 101A
        .dw v_wdt               ; 101C
        .dw v_nmi               ; 101E

reset:  di                      ; 1020
        mov IE0, #0
        mov IE1, #0
        mov SYS, #$46
        mov SPH, #$03
        mov SPL, #$C0
        mov MMU1, #KERNEL_BANK
        mov MMU2, #4
        mov MMU4, #3
        cyc 411                 ; enter the kernel on the cycle the console's internal ROM does: 484
        push r0                 ;   after reset (measured at 2054 with that ROM as a black box,
        pop r0                  ;   docs/hardware-plan.md step 1); the pad's steps are odd, and a
        jmp k_start             ;   push and pop (21) make the total even

irq_return:
        iret

; Each interrupt reaches its kernel entry point through a jump, which matches the console's internal
; ROM in time: measured as a black box, its Timer1 interrupt reaches the kernel's handler 6 cycles
; later than a vector straight to the entry point does, the cost of one jmp (docs/hardware-plan.md
; step 1). How it gets there is not known, only when.
v_timer0:
        jmp k_timer0
v_ext:  jmp k_ext
v_uart: jmp k_uart
v_lcd:  jmp k_lcd
v_timer1:
        jmp k_timer1
v_clock:
        jmp k_clock
v_pio:  jmp k_pio
v_wdt:  jmp k_wdt
v_nmi:  jmp k_nmi
