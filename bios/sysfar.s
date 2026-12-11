; System services in kernel bank 6, run at MMU2 (4000-5FFF) through `far2` stubs in system.s
; (spec 6, System): the 78 pop-ups and warning tone, the 79 and 81 dialogs, 76, 77, 7A, 80.
; Interrupts keep working while they wait: the interrupt stubs map each handler's bank at MMU2
; and put this bank back. Code here must not read cart pointers in 4000-5FFF.
;
; The dialogs and pop-ups are our own design: a framed box and our font (font mode 1, 8 x 16
; cells), at the positions, keys and touch cells the spec gives.

; ---------------------------------------------------------------- 76, 77 VRAM byte
; 76: r11 = the VRAM byte at rr8, through FC00-FC01; rr12 = FC01. Others kept.
vram_read_far:
        pushw rr0
        pushw rr2
        call vram_at
        mov DMY1, r1
        mov DMX1, r2
        mov DMY2, #$F0          ; extended-RAM line F0 is FC00
        mov DMX2, #0
        mov r0, #$87            ; VRAM to extended RAM, opaque
        call dma_run
        mov r0, $FC00
        mov r11, r0
        movw rr12, #$FC01
        popw rr2
        popw rr0
        ret

; 77: the VRAM byte at rr8 = r10 (and rr8 + 1 = whatever FC01 holds). Keeps every register.
vram_write_far:
        pushw rr0
        pushw rr2
        mov r0, r10
        mov $FC00, r0
        call vram_at
        mov DMY2, r1
        mov DMX2, r2
        mov DMY1, #$F0
        mov DMX1, #0
        mov r0, #$85            ; extended RAM to VRAM, opaque
        call dma_run
        popw rr2
        popw rr0
        ret

; VRAM address rr8 (page 0 below C000, else page 1): DMVP for it, r1 = its screen column,
; r2 = its first row; an 8-pixel copy down the column. Changes r0, r3.
vram_at:
        movw rr0, rr8
        clr r2
        subw rr0, #$A000
        cmpw rr0, #$2000
        br c, .p0
        subw rr0, #$2000
        mov r2, #3
.p0:    mov DMVP, r2
        movw rr2, #40           ; 40 bytes a column
        div rr0, rr2            ; r1 = column, r2 = byte in it
        sll r2
        sll r2
        mov DMDX, #7
        mov DMDY, #0
        ret

; ---------------------------------------------------------------- 7A key lines
; P1 = NOT low byte of (r1:r0 x 4), P2 = NOT its high byte, P3 bit 4 = NOT r1 bit 6.
key_lines_far:
        cyc 16                  ; timing parity (conformance/7a)
        pushw rr0
        sll r0
        rlc r1
        sll r0
        rlc r1
        com r0
        mov P1, r0
        com r1
        mov P2, r1
        popw rr0
        bset P3, #4
        bbc r1, #6, .ret
        bclr P3, #4
.ret:   ret

; ---------------------------------------------------------------- 80 big save slot
; The slot (F800 or FA00) whose first byte is r0: rr0 = its data, carry clear. Otherwise
; carry set and rr0 = the slot to use, from the two second bytes a = F801, b = FA01.
big_slot_far:
        cmp r0, $F800
        br z, .fa
        cmp r0, $FA00
        br z, .fb
        push r2
        push r3
        mov r2, $F801
        mov r3, $FA01
        cmp r3, r2              ; a = b: A
        br z, .na
        cmp r2, #$FF            ; a = FF, b = 00: A
        br nz, .a0
        cmp r3, #0
        br z, .na
.a0:    cmp r2, #0              ; a = 00, b = FF: B
        br nz, .cmp
        cmp r3, #$FF
        br z, .nb
.cmp:   cmp r3, r2              ; else A if b >= a
        br nc, .na
.nb:    movw rr0, #$FA02
        br .new
.na:    movw rr0, #$F802
.new:   pop r3
        pop r2
        setc
        ret
.fa:    movw rr0, #$F802
        br .found
.fb:    movw rr0, #$FA02
.found: pad 1                   ; timing parity
        clrc
        ret

; ---------------------------------------------------------------- 79 exit dialog
; r2 = 0 draw, 1 run, other: close. r6, r7 kept.
exit_dialog_far:
        cmp r2, #2              ; close (r2 2 and up): r6, r7 are not touched
        br ult, .open
        cyc 86                  ; timing parity (conformance/79)
        jmp blink_close
.open:  pushw rr6
        clr r3                  ; the choices' rows as drawn here
        call .go
        popw rr6
        ret
.go:    cmp r2, #0
        br z, .draw
        cmp r2, #1
        jmp z, choice_run
        jmp blink_close
.draw:  pad 255                 ; timing parity: the console's draw takes about 37,000
        pad 255                 ; cycles (spec 79), ours less
        pad 255
        pad 226
        bset SYS_FLAGS2, #7     ; the pop-ups wait until the answer
        call svc_show0
        clr r0
        mov PAGE_BOOK, r0
        clr r8
        call svc_text_back      ; as 2D 0
        call svc_transparency   ; as 2C 0
        mov r8, #1
        call svc_font_mode      ; 8 x 16 cells
        clr r13
        call draw_box
        movw rr8, #$0203
        movw rr12, #str_exit
        call svc_string_cell
        ; on into choice_draw

; Draw the confirm label and the choices (r3 rows below 79's) and start the blink. r0 = 0.
choice_draw:
        mov r8, #10
        mov r9, #6
        add r9, r3
        movw rr12, #str_enter
        call svc_string_cell
        mov r0, #$20            ; "yes", blink phase 0
        mov DLG_STATE, r0
        call draw_choices
        call blink_start
        clr r0
        ret

; ---------------------------------------------------------------- 81 yes/no choice
; r2 = 1 run, 2: r0 = 0 only, other: draw. Two text rows below 79's choices. r6, r7 kept.
yes_no_far:
        cmp r2, #2
        br z, .two
        pushw rr6
        mov r3, #2
        call .go
        popw rr6
        ret
.go:    cmp r2, #1
        br z, choice_run
        br choice_draw
.two:   nops 6                  ; timing parity (conformance/81)
        clr r0
        ret

; The dialogs' loop (r3 = 0 for 79, 2 for 81): every event goes to 78 first; Left/Right and
; the touch cells choose, A or the confirm cells answer (r0 = 0 yes, 1 no, carry clear); the
; blink timer redraws; other timer events are dropped; anything else goes back to the cart
; with carry set (r0, r1).
choice_run:
        push r3                 ; 2F with nothing queued leaves r2, r3 changed
        call svc_get_event
        pop r3
        cmp r0, #0
        br z, choice_run
        push r0
        push r1
        push r3
        call svc_sys_keys
        pop r3
        pop r1
        pop r0
        mov r4, r0              ; a touch, as a cell of 79's layout
        cmp r0, #$83
        br nc, .key
        cmp r3, #0
        br z, .key
        sub r4, #26
.key:   cmp r0, #$85
        br z, .yes
        cmp r0, #$86
        br z, .no
        cmp r0, #$8B
        br z, .ok
        cmp r0, #$83
        br nc, .other
        cmp r4, #$39            ; (4,4), (5,4)
        br z, .yes
        cmp r4, #$3A
        br z, .yes
        cmp r4, #$3D            ; (8,4), (9,4)
        br z, .no
        cmp r4, #$3E
        br z, .no
        cmp r4, #$54            ; (5,6)-(7,6)
        br c, .other
        cmp r4, #$57
        br c, .ok
.other: mov r4, DLG_STATE
        and r4, #$0F
        add r4, #EV_TIMER
        cmp r0, r4
        br z, .blink
        mov r4, r0
        and r4, #$F0
        cmp r4, #EV_TIMER
        br z, choice_run
        setc
        ret
.blink: mov r0, DLG_STATE
        xor r0, #$10
        mov DLG_STATE, r0
        call draw_choices
        call blink_start
        jmp choice_run
.yes:   mov r0, DLG_STATE
        or r0, #$20
        br .sel
.no:    mov r0, DLG_STATE
        and r0, #$DF
.sel:   mov DLG_STATE, r0
        call svc_click
        jmp choice_run
.ok:    call blink_close
        call svc_click
        cmp r3, #0
        br nz, .res
        bclr SYS_FLAGS2, #7
.res:   mov r0, DLG_STATE       ; bit 5 set: 0, else 1
        swap r0
        srl r0
        and r0, #1
        xor r0, #1
        clrc
        ret

; "yes" at column 8 and "no" at column 16 of row 4 + r3; in blink phase 1 the selected one
; inverse.
draw_choices:
        mov r8, #8
        mov r9, #4
        add r9, r3
        movw rr12, #str_yes
        call svc_string_cell
        mov r8, #16
        movw rr12, #str_no
        call svc_string_cell
        mov r0, DLG_STATE
        bbc r0, #4, .ret
        mov r8, #8
        movw rr12, #str_yes
        bbs r0, #5, .inv
        mov r8, #16
        movw rr12, #str_no
.inv:   call svc_string_cell_inv
.ret:   ret

; Start the blink timer (10 counts); its number goes in DLG_STATE bits 0-3. Changes r0, r1.
blink_start:
        movw rr0, #10
        call svc_timer_start
        and r0, #$0F
        mov r1, DLG_STATE
        and r1, #$F0
        or r1, r0
        mov DLG_STATE, r1
        ret

; Stop the blink timer (if running, as 32 does) and remove its queued event. r0 = 0, r1 =
; the timer's count, low byte.
blink_close:
        mov r1, DLG_STATE
        and r1, #$0F
        cmp r1, #7
        br nc, .none
        mov r0, r1
        push PS1
        di
        pushw rr2
        call timer_addr         ; rr2 = timer r1's state, count
        mov r1, @rr2
        cmp r1, #1
        br nz, .stopped
        clr r1
        mov @rr2, r1
.stopped:
        mov r1, 2(rr2)
        popw rr2
        pop PS1
        add r0, #EV_TIMER
        call queue_remove
.none:  clr r0
        ret

; The box: a frame over x 8-184, y 40-121, cleared inside, on page r13. Keeps every
; register but r8-r12.
draw_box:
        movw rr8, #$0828
        movw rr10, #$B152       ; 177 x 82
        mov r12, #3
        call fill_rect
        movw rr8, #$0A2A
        movw rr10, #$AD4E       ; 173 x 78
        clr r12
        jmp fill_rect

; ---------------------------------------------------------------- 78: 89, 8A, A8
sys_keys_far:
        cmp r0, #EV_OFF_WARN
        br z, warn_tone
        bbs SYS_FLAGS2, #7, .no ; popup's own tests first, before the registers are saved
        btst SYS_FLAGS, #$90
        br nz, .no
        cmp r0, #$89
        br z, .go
        bbc SYS_FLAGS, #3, .no
.go:    pushw rr0               ; 89 keeps every register
        pushw rr2
        pushw rr4
        pushw rr6
        pushw rr8
        pushw rr10
        pushw rr12
        pushw rr14
        call popup
        popw rr14
        popw rr12
        popw rr10
        popw rr8
        popw rr6
        popw rr4
        popw rr2
        popw rr0
        clrc
        ret
.no:    pad 1                   ; timing parity
        clrc
        ret

; A8: if the countdown is 3 or more, a short tone on channel 0 (higher near the end), heard
; even while the timers are frozen. Changes r1-r4 (r2 = the countdown).
warn_tone:
        mov r2, AUTO_OFF
        cmp r2, #3
        br c, .quiet
        clr r4                  ; the sequence's 24-bit address: bank 6, 4000-5FFF
        cmp r2, #9
        movw rr2, #warn_low + $8000
        br nc, .seq
        movw rr2, #warn_high + $8000
.seq:   clr r0
        mov r1, #1
        call svc_tone_seq
        clr r0
        mov r1, #1
        call svc_tone_ctl
        bset SYS_FLAGS2, #4
.ret:   ret
.quiet: pad 2                   ; timing parity
        ret

warn_low:
        .db $45, $C0, 8, 0, 0, 0
warn_high:
        .db $4C, $C0, 4, $80, 0, 2, $4C, $C0, 4, 0, 0, 0

; The Sound (r0 = 89) or Pause (8A, if 82 allowed it) pop-up, unless the 79 dialog or another
; pop-up is up.
popup:  bbs SYS_FLAGS2, #7, .ret
        mov r1, SYS_FLAGS
        and r1, #$90
        br nz, .ret
        mov r1, #$80            ; Sound: 00A8 bit 7 freezes the timers
        cmp r0, #$89
        br z, .open
        bbc SYS_FLAGS, #3, .ret
        mov r1, #$10            ; Pause: bit 4
.open:  mov r2, DLG_STATE       ; what closing puts back
        push r2
        push ZP_TEXT_ATTR
        push ZP_BLIT_DMC
        push ZP_FONT_MODE
        push SGC
        push ZP_TEXT_FLAGS
        push SYS_FLAGS
        push INPUT_FLAGS
        or SYS_FLAGS, r1
        push r0
        call svc_click
        and SGC, #$7F
        call darken
        mov r13, ZP_SHOWN
        call draw_box
        mov r8, #1
        call svc_font_mode
        mov ZP_TEXT_ATTR, #$C0
        bset ZP_BLIT_DMC, #0
        and INPUT_FLAGS, #$FC   ; buttons and touch, no wait
        bset INPUT_FLAGS, #2
        pop r0
        cmp r0, #$89
        br z, sound_popup
        movw rr8, #$0604        ; Pause: only Pause closes it
        movw rr12, #str_pause1
        call svc_string_cell
        movw rr8, #$0605
        movw rr12, #str_pause2
        call svc_string_cell
.pause: movw rr12, #pause_codes
        call popup_pass
        cmp r0, #$8A
        br z, popup_close
        call popup_act
        br .pause
.ret:   ret

; Left or (4,4): on; Right, (8,4) or (9,4): mute; A or (5,6)-(7,6): close. 00BC bit 5 = mute.
sound_popup:
        movw rr8, #$0203
        movw rr12, #str_sound
        call svc_string_cell
        movw rr8, #$0A06
        movw rr12, #str_enter
        call svc_string_cell
.draw:  movw rr8, #$0804
        movw rr12, #str_on
        call svc_string_cell
        movw rr8, #$1004
        movw rr12, #str_mute
        call svc_string_cell
        movw rr8, #$0804
        movw rr12, #str_on
        bbc SYS_FLAGS2, #5, .inv
        movw rr8, #$1004
        movw rr12, #str_mute
.inv:   call svc_string_cell_inv
.loop:  movw rr12, #sound_codes
        call popup_pass
        call popup_act
        cmp r0, #$85
        br z, .on
        cmp r0, #$39
        br z, .on
        cmp r0, #$86
        br z, .mute
        cmp r0, #$3D
        br z, .mute
        cmp r0, #$3E
        br z, .mute
        cmp r0, #$8B
        br z, popup_close
        cmp r0, #$54
        br c, .loop
        cmp r0, #$57
        br c, popup_close
        br .loop
.on:    bclr SYS_FLAGS2, #5
        br .set
.mute:  bset SYS_FLAGS2, #5
.set:   call svc_click
        br .draw

; Close: the click, the cart's page shown again, and the state put back (009D bit 6 clear;
; after Sound, SGC bit 7 as the choice and the generators say).
popup_close:
        pop INPUT_FLAGS
        call svc_click
        call svc_flip
        mov r3, SYS_FLAGS       ; bit 7: it was the Sound pop-up
        pop SYS_FLAGS
        pop ZP_TEXT_FLAGS
        bclr ZP_TEXT_FLAGS, #6
        pop SGC
        bbc r3, #7, .sgc
        call tone_refresh
.sgc:   pop ZP_FONT_MODE
        pop ZP_BLIT_DMC
        pop ZP_TEXT_ATTR
        pop r2
        mov DLG_STATE, r2
        ret

; Each pop-up's codes, in the order it looks for them (spec 6, 78, "The two pop-ups"). Pause:
; Pause, Power, A8, Sound. Sound: the closing codes (A, touch (5,6)-(7,6)), "on" (Left, (4,4)),
; "mute" (Right, (8,4), (9,4)), Power, A8, then Sound and Pause.
pause_codes:
        .db $8A, EV_POWER, EV_OFF_WARN, $89, 0
sound_codes:
        .db $8B, $54, $55, $56, $85, $39, $86, $3D, $3E, EV_POWER, EV_OFF_WARN, $89, $8A, 0

; Power powers off and A8 sounds the warning; anything else (r0) is the caller's. Keeps r0.
popup_act:
        cmp r0, #EV_POWER
        jmp z, svc_power_off
        cmp r0, #EV_OFF_WARN
        br nz, .ret
        push r0
        call warn_tone
        pop r0
.ret:   ret

; One pass of a pop-up's polling, without waiting: the key scan (as 2F's), then the first code
; of the 00-terminated list at rr12 that is queued anywhere has its oldest entry taken, r0 =
; that code. If none is, the oldest entry of each code 01-8F goes and r0 = 0; events 00 and
; 90 and above always stay queued, in order, for the cart.
popup_pass:
        bbc INPUT_FLAGS, #3, .find
        bbs INPUT_FLAGS, #6, .find
        bclr INPUT_FLAGS, #3
        call key_scan
.find:  mov r0, (rr12)+
        cmp r0, #0
        br z, .purge
        call queue_take
        br nc, .find
        ret
.purge: clr r10                 ; codes 01-8F, lowest first
.code:  call queue_min
        cmp r11, #$FF
        br z, .done
        mov r0, r11
        call queue_take
        mov r10, r11
        br .code
.done:  clr r0
        ret

; Take the oldest queued event with code r0, keeping the rest in order. Carry set if there was
; one. Changes r2-r9.
queue_take:
        push PS1
        di
        clr r9                  ; 1 once it is taken
        movw rr2, QUEUE_READ    ; read from rr2, write back at rr4
        movw rr4, rr2
.next:  movw rr6, QUEUE_WRITE
        cmpw rr2, rr6
        br z, .end
        mov r6, (rr2)+
        mov r7, (rr2)+
        cmpw rr2, #QUEUE_END
        br nz, .chk
        movw rr2, #QUEUE
.chk:   cmp r9, #0
        br nz, .keep
        cmp r6, r0
        br nz, .keep
        mov r9, #1
        br .next
.keep:  mov (rr4)+, r6
        mov (rr4)+, r7
        cmpw rr4, #QUEUE_END
        br nz, .next
        movw rr4, #QUEUE
        br .next
.end:   movw QUEUE_WRITE, rr4
        pop PS1
        cmp r9, #0
        br z, .no
        setc
        ret
.no:    clrc
        ret

; r11 = the lowest queued code above r10 and below 90, or FF if there is none. Changes r2-r7.
queue_min:
        push PS1
        di
        mov r11, #$FF
        movw rr2, QUEUE_READ
.next:  movw rr6, QUEUE_WRITE
        cmpw rr2, rr6
        br z, .end
        mov r6, (rr2)+
        mov r7, (rr2)+
        cmpw rr2, #QUEUE_END
        br nz, .chk
        movw rr2, #QUEUE
.chk:   cmp r6, r10
        br ule, .next
        cmp r6, #$90
        br nc, .next
        cmp r6, r11
        br nc, .next
        mov r11, r6
        br .next
.end:   pop PS1
        ret

; The shown page, one pen step darker (pens 0, 1, 2, 3 to 1, 2, 3, 3), copied to the hidden
; page, which is then shown (as 57).
darken: push DMPL
        mov r0, #2              ; page 0 to 1
        cmp ZP_SHOWN, #0
        br z, .p
        mov r0, #1              ; page 1 to 0
.p:     mov DMVP, r0
        mov DMY1, #0
        mov DMX1, #0
        mov DMY2, #0
        mov DMX2, #0
        mov DMDY, #199
        mov DMDX, #159
        mov DMPL, #$F9
        mov r0, #$81
        call dma_run
        pop DMPL
        jmp svc_flip

str_exit:       .db "EXIT THE GAME?", 0
str_yes:        .db "YES", 0
str_no:         .db "NO", 0
str_enter:      .db "ENTER", 0
str_sound:      .db "SOUND", 0
str_on:         .db "ON", 0
str_mute:       .db "MUTE", 0
str_pause1:     .db "PRESS PAUSE", 0
str_pause2:     .db "TO CONTINUE", 0
