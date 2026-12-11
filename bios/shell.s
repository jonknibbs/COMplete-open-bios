; The shell: the menu (menu.s, kernel bank 3), or with the "start with slot 1" setting the cart
; in slot 1 straight away; and the launch itself.

; Select slot 1 or 2: P3 bits 6-7 only, the rest as P3 reads, in one write with interrupts
; masked (spec 2.2 and "The link lines"). Keeps every register and the flags.
p3_slot1:
        push r0
        mov r0, #$40
        br p3_slot
p3_slot2:
        push r0
        mov r0, #$80
p3_slot:
        push PS1
        di
        push r1
        mov r1, P3
        and r1, #$3F
        or r1, r0
        mov P3, r1
        pop r1
        pop PS1
        pop r0
        ret

; Send message r2 to every present cart, slot 1 first (spec 2.2).
init_carts:
        mov r0, SLOT1_BANK
        cmp r0, #0
        br z, .s2
        call p3_slot1
        push r2
        push MMU4               ; a handler may map its own bank there
        call message_bank
        pop MMU4
        pop r2
.s2:    mov r0, SLOT2_BANK
        cmp r0, #0
        br z, .done
        call p3_slot2
        push r2
        push MMU4
        call message_bank
        pop MMU4
        pop r2
.done:  call p3_slot1
        ret

; Call the cart whose header is in bank r0 (slot already selected) with message r2.
message_bank:
        mov MMU2, r0
        mov MMU3, r0
        movw rr4, $4002         ; entry address
        movw CART_ENTRY, rr4    ; the header copies of the cart being called (spec 2.5)
        mov r0, $4001           ; entry bank
        mov LAUNCH_BANK, r0
        mov MMU2, r0
        mov PS0, #0
        call rr4
        ret

; Call the launched cart with message r2: its entry bank at MMU2, its slot selected.
cart_message:
        mov r0, LAUNCH_BANK
        mov MMU2, r0
        movw rr4, CART_ENTRY
        mov PS0, #0
        call rr4
        ret

; ---------------------------------------------------------------- run a cart
shell:  mov MMU4, #3
        call boot_tick          ; bank 3: the tick's power-on history (spec 2.5)
        call hs_init
        call apply_settings
        call welcome            ; bank 3: the greeting, if a name is set
        mov r0, SET_START
        cmp r0, #1
        br nz, to_menu
        mov r0, CART_PRESENT
        bbs r0, #0, shell_slot1
to_menu:
        mov MMU4, #3
        jmp menu
shell_slot1:
        call p3_slot1
        mov r0, SLOT1_BANK
        br launch
shell_slot2:
        call p3_slot2
        mov r0, SLOT2_BANK

; Launch the cart whose header is in bank r0 (its slot selected): init to every present cart,
; then the start message with the machine as spec 2.4 gives it.
launch: push r0
        push P3
        call detect_carts
        pop r1                  ; 017C bit 2: the slot being launched (the pick, spec 1.6, 2.4)
        push r1
        mov r2, CART_PRESENT
        bclr r2, #2
        bbc r1, #7, .pick
        bset r2, #2
.pick:  mov CART_PRESENT, r2
        call launch_tick        ; bank 3: the tick restarted just before the init; r2 = TICKS
        push r2
        mov r2, #MSG_INIT
        call init_carts
        pop r3
        pop r1                  ; the launched slot back: bits 6-7 only, the rest of P3 as
        and r1, #$C0            ;   it reads (a cart's init may have changed its lines)
        mov r2, P3
        and r2, #$3F
        or r2, r1
        mov P3, r2
        pop r0
        mov MMU2, r0
        call start_screen       ; bank 3, at MMU4 still; r3 = the tick count at the restart
        movw rr2, $4002
        movw CART_ENTRY, rr2
        mov r1, $4001
        mov LAUNCH_BANK, r1
        mov r0, #4
        mov ACTIVE_APP, r0
        di                      ; the machine as a cart finds it at the start message
        mov SPH, #$03
        mov SPL, #$FF
        mov LCH, #$07
        mov LCV, #$27
        mov LCDC, #$B0
        mov DMPL, #$E4
        mov SGC, #0
        mov MMU3, #0
        mov MMU4, #3
        mov r0, #4
        mov INPUT_FLAGS, r0
        bset SYS_FLAGS2, #0
        clr r0
        mov SYS_FLAGS, r0
        call svc_systimer_restart2
        call queue_clear        ; the queue is empty at the start message
        bset TEXT_FLAGS, #6     ; as the start screen's drawing leaves it
        mov IE0, #0
        mov IE1, #$50
        ei
        mov r0, LAUNCH_BANK     ; start: called with SP = 03FF, so the cart sees 03FD
        mov MMU2, r0
        movw rr4, CART_ENTRY
        mov PS0, #0
        mov r2, #MSG_RUN
        call rr4
        cmp r0, #0
        br nz, .exit
.step:  mov r2, #MSG_STEP       ; the step loop (spec 2.2)
        call cart_message
        cmp r0, #2
        br z, .exit
        cmp r0, #3
        br z, .exit
        br .step
.exit:  mov r2, #MSG_EXIT
        call cart_message
        clr r0
        mov ACTIVE_APP, r0
        jmp to_menu
