; Our internal ROM (1000-1FFF), for emulators: the hardware vectors and the reset code. It does
; what the console's internal ROM does as far as the kernel can tell (spec 1.8): it routes each
; interrupt to the kernel's fixed entry point for it, and at reset maps kernel banks 2, 4 and 3
; at MMU1, MMU2 and MMU4, sets SP and SYS, and enters the kernel at 2054. So the same kernel
; runs under either internal ROM.

        .org $1000
        .dw irq_return          ; 1000 DMA: only wakes `halt`
        .dw k_timer0            ; 1002
        .dw irq_return          ; 1004
        .dw k_ext               ; 1006
        .dw k_uart              ; 1008
        .dw irq_return          ; 100A
        .dw irq_return          ; 100C
        .dw k_lcd               ; 100E
        .dw irq_return          ; 1010
        .dw k_timer1            ; 1012
        .dw irq_return          ; 1014
        .dw k_clock             ; 1016
        .dw irq_return          ; 1018
        .dw k_pio               ; 101A
        .dw k_wdt               ; 101C
        .dw k_nmi               ; 101E

reset:  di                      ; 1020
        mov IE0, #0
        mov IE1, #0
        mov SYS, #$46
        mov SPH, #$03
        mov SPL, #$C0
        mov MMU1, #KERNEL_BANK
        mov MMU2, #4
        mov MMU4, #3
        jmp k_start

irq_return:
        iret
