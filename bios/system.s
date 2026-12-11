; System services: banks, vectors, slots, power (spec section 5 System).

; 45: r0 = 2, 3 or 4: map bank r2 at MMU2, MMU3 or MMU4.
svc_map_bank:
        cmp r0, #2
        br nz, .m3
        mov MMU2, r2
        ret
.m3:    cmp r0, #3
        br nz, .m4
        mov MMU3, r2
        ret
.m4:    cmp r0, #4
        br nz, .ret
        mov MMU4, r2
.ret:   ret

; 6F: vector r0 (< 6) = rr2. The bank byte is not set.
svc_set_vector:
        cmp r0, #6
        br uge, .ret
        pushw rr4
        clr r4
        mov r5, r0
        addw rr4, rr4
        push PS1                ; never a half-written vector
        di
        movw VEC_UART(rr4), rr2
        nop                     ; timing parity
        nop
        nop
        nop
        nop
        nop
        pop PS1
        popw rr4
.ret:   ret

svc_slot_out:
        push r0
        mov r0, CROSS_SLOT
        cmp r0, #0
        br z, .none
        clr r0
        mov CROSS_SLOT, r0
        pop r0
        jmp svc_swap_slot
.none:  pop r0
        ret

; 7E: call the active application. Returns r0 = 0.
svc_call_app:
        clr r0                  ; the spec allows returning r0 = 0 (no cart calls 7E)
        ret

; 6E: power off (spec 6, 6E). The cart gets message 2 here, in bank 2 (its handler may map
; any bank); the rest runs in kernel bank 3 (power.s) and never returns.
svc_power_off:
        mov r0, ACTIVE_APP
        cmp r0, #4
        br nz, .off
        mov r2, #MSG_EXIT
        call cart_message
.off:   di                      ; no cart handler may run with bank 3 at MMU4
        mov MMU4, #3
        jmp power_off

; 43, 46: r0 = the byte at rr8 with bank r10 mapped in the window holding rr8: MMU3 for
; 6000-7FFF, MMU4 for any other address. The MMU is put back.
svc_far_read:
        pad 5                  ; timing parity (conformance/43, 46)
        mov r0, r8
        and r0, #$E0
        cmp r0, #$60
        br nz, .m4
        push MMU3
        mov MMU3, r10
        mov r0, @rr8
        pop MMU3
        ret
.m4:    push MMU4
        mov MMU4, r10
        mov r0, @rr8
        pop MMU4
        ret

; 47: copy r11 bytes (0 = 256) from bank r10, rr8 (6000-7FFF through MMU3, else MMU4) to
; rr2; at the window's end the copy goes on at its start with the next bank. Keeps every
; register.
svc_far_copy:
        pad 1                   ; timing parity (spec 47: about 330 plus 46 a byte)
        pushw rr0
        pushw rr2
        pushw rr8
        pushw rr10
        push MMU3
        push MMU4
        mov r1, r11             ; bytes left (0: 256)
.map:   mov r0, r8
        and r0, #$E0
        cmp r0, #$60
        br nz, .m4
        mov MMU3, r10
        br .byte
.m4:    mov MMU4, r10
.byte:  mov r0, (rr8)+
        mov (rr2)+, r0
        cmp r9, #0              ; at the window's end?
        br z, .edge
.next:  dbnz r1, .byte
        br .done
.edge:  mov r0, r8
        and r0, #$1F
        br nz, .next
        subw rr8, #$2000
        inc r10
        dbnz r1, .map
.done:  pop MMU4
        pop MMU3
        popw rr10
        popw rr8
        popw rr2
        popw rr0
        ret

; The ADPCM decode table, where carts' sample players read it (spec 6, "The decode table
; carts read directly"): 256 bytes at 36D4 in kernel bank 2, made by crates/obios/src/sound.rs
; from the spec's step and next-state tables.
        .if $ > ADPCM_TABLE
        .error "kernel bank 2 code has reached the ADPCM table at 36D4: move code after it"
        .endif
        .org ADPCM_TABLE
        .incbin "adpcmtab.bin"
; 72: select the other slot (swap P3 bits 6 and 7).
svc_swap_slot:
        push r0
        mov r0, P3
        xor r0, #$C0
        mov P3, r0
        pop r0
        ret

; 73: the next 1D or 56 draws from the other slot.
svc_cross_slot:
        push r0
        mov r0, #1
        mov CROSS_SLOT, r0
        pop r0
        ret

; 74: if cross-slot drawing is armed, swap slots. 75: disarm it and swap back.
svc_slot_in:
        push r0
        mov r0, CROSS_SLOT
        cmp r0, #0
        pop r0
        br z, .ret
        jmp svc_swap_slot
.ret:   ret

; 78: system keys. 88 powers off; 89, 8A and A8 are handled in kernel bank 6 (sysfar.s);
; any other code: nothing, carry clear.
svc_sys_keys:
        cmp r0, #EV_POWER
        jmp z, svc_power_off
        cmp r0, #$89
        br z, .far
        cmp r0, #$8A
        br z, .far
        cmp r0, #EV_OFF_WARN
        br z, .far
        pad 2                   ; timing parity
        clrc
        ret
.far:   far2 sys_keys_far

; 82, 83: allow / forbid the Pause pop-up.
svc_pause_on:
        bset SYS_FLAGS, #3
        ret
svc_pause_off:
        bclr SYS_FLAGS, #3
        ret

; Services in kernel bank 6 (sysfar.s), at MMU2.
svc_vram_read:                  ; 76
        far2 vram_read_far
svc_vram_write:                 ; 77
        far2 vram_write_far

svc_exit_dialog:                ; 79
        far2 exit_dialog_far
svc_key_lines:                  ; 7A
        far2 key_lines_far
svc_big_slot:                   ; 80
        far2 big_slot_far
svc_yes_no:                     ; 81
        far2 yes_no_far

; 4C runs in kernel bank 7 (save.s): it reads only battery RAM.
svc_record:
        far2 record_far

; rr0 = today's date as a score-table word (defs.s, HS): year << 9, month << 5, day. Keeps
; every other register. Here in bank 2 so that 4C (bank 7) and the apps can share it.
hs_date:
        push r2
        push r3
        push PS1                ; the clock interrupt mustn't roll the date between the reads
        di
        mov r0, CLOCK           ; year, then the top bit of the month
        mov r1, CLOCK + 1
        mov r3, CLOCK + 2
        pop PS1
        sll r0
        mov r2, r1
        srl r2
        srl r2
        srl r2
        or r0, r2
        and r1, #7              ; the month's low 3 bits, then the day
        swap r1
        sll r1
        or r1, r3
        pop r3
        pop r2
        ret
