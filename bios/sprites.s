; The extension services' gate (8A and up, from extras.s's ext_none) and the sprite services 8E-90
; (docs/extensions.md, "Sprites"): draw a table of sprites clipped to the screen through 1D, step
; their animation frames, and test two for overlap. Kernel bank SPRITE_BANK, at MMU2 (4000-5FFF),
; so a table must not lie in 4000-5FFF (a game's RAM never does). PS0 = 00, as 1D needs.
;
; The gate: a number past the service table gets here with MMU2 mapped to this bank and, on the
; stack, the cart's MMU2, the cart's rr6 and the return address to the cart. r7 is the number and
; r6 is free, as is r7 once the table has been read: every service here may use r6 and r7 and
; ends with `jmp ext_exit` (gate.s, in bank 2), which puts back MMU2 and rr6. Registers r0-r5 and r8-r15 are the cart's.
EXT_FIRST = $8A
ext_gate:
        cmp r7, #EXT_FIRST + (ext_table_end - ext_table) / 2
        br c, .known
        jmp ext_exit
.known: sub r7, #EXT_FIRST
        clr r6
        addw rr6, rr6
        movw rr6, ext_table(rr6)
        jmp rr6
ext_table:
        .dw mx_go_start         ; 8A-8D: the mixer (mixer.s, in MIXER_BANK at MMU4; trampolines below)
        .dw mx_go_control
        .dw mx_go_effect
        .dw mx_go_status
        .dw sprites_draw_far    ; 8E
        .dw sprites_animate_far ; 8F
        .dw sprites_collide_far ; 90
        .dw tw_open             ; 91-94: the text window (textwin.s)
        .dw tw_show
        .dw tw_choose
        .dw tw_close
ext_table_end:

; The mixer's trampolines: map its bank at MMU4 (the game's tune is read through MMU3; both put
; back), call the service there and leave by ext_exit. Carry is as the service leaves it.
        .macro mx_go name, target
\name:
        push MMU3
        push MMU4
        mov MMU4, #MIXER_BANK
        call \target
        pop MMU4
        pop MMU3
        jmp ext_exit
        .endm
        mx_go mx_go_start, mixer_start
        mx_go mx_go_control, mixer_control
        mx_go mx_go_effect, mixer_effect
        mx_go mx_go_status, mixer_status

; An entry is 14 bytes: +0 flags (1D's, bit 1 = hidden), +1 source bank, +2 x (signed word),
; +4 y (signed word), +6 line and +7 position of frame 0 on the sheet, +8 width, +9 height,
; +10 frames, +11 ticks a frame shows, +12 the frame, +13 ticks left.

; 8E: rr0 = the table, r2 = the entries, r3 = the page (0, 1, 2 hidden, 3 shown). r4 = drawn.
; Register use: rr2 the entry, r5 entries left, r6 the page bits for 1D's r15, r4 the count;
; r8-r15 are 1D's arguments. Everything but r4 (and r6, r7) is put back.
sprites_draw_far:
        pushw rr0
        pushw rr2
        push r5
        pushw rr8
        pushw rr10
        pushw rr12
        pushw rr14
        clr r4
        clr r6                  ; the page bits: 0 page 0, 2 page 1, 4 the shown page
        and r3, #3
        br z, .pm
        cmp r3, #3
        br nz, .not3
        mov r6, #4
        br .pm
.not3:  cmp r3, #1
        br nz, .hid
        mov r6, #2
        br .pm
.hid:   mov r6, SHOWN_PAGE      ; the hidden page: the other one than the shown
        xor r6, #1
        sll r6
.pm:    mov r5, r2
        movw rr2, rr0
        cmp r5, #0
        br nz, .entry
        jmp .done
.entry: mov r0, @rr2
        bbc r0, #1, .shown
        jmp .next
.shown: and r0, #$F9            ; bit 1 (hidden) and bit 2 are not 1D's here: the page is r3's
        or r0, r6
        mov r15, r0
        mov r0, 1(rr2)
        mov r14, r0
        movw rr0, 2(rr2)        ; across: x, the sheet line, the width; mirror (bit 6) reverses it
        mov r7, 8(rr2)
        mov r11, #200
        clr r13
        bbc r15, #6, .xf
        inc r13
.xf:    call clip_axis
        br nc, .xok
        jmp .next
.xok:   mov r8, r0
        mov r12, r7
        mov r10, r1             ; where the source starts, further on by the cut
        clr r0                  ; the frame's offset along the line: frame x width (strips of
        clr r1                  ; two or more frames only)
        mov r7, 10(rr2)
        cmp r7, #2
        br c, .nf
        mov r1, 12(rr2)
        mov r7, 8(rr2)
        mult rr0, r7
.nf:    mov r7, 6(rr2)
        add r7, r1
        add r10, r7
        movw rr0, 4(rr2)        ; down: y, the sheet position, the height; flip (bit 7)
        mov r7, 9(rr2)
        mov r11, #160
        clr r13
        bbc r15, #7, .yf
        inc r13
.yf:    call clip_axis
        br c, .next
        mov r9, r0
        mov r13, r7
        mov r7, 7(rr2)
        add r7, r1
        mov r11, r7
        call svc_blit
        inc r4
.next:  addw rr2, #14
        dbnz r5, .more
        br .done
.more:  jmp .entry
.done:  popw rr14
        popw rr12
        popw rr10
        popw rr8
        pop r5
        popw rr2
        popw rr0
        clrc
        jmp ext_exit

; One axis of the clip. In: rr0 = the sprite's coordinate (signed), r7 = its size (1 to the
; screen's), r11 = the screen's size (200 across, 160 down), r13 = 0, or not 0 if the source is
; read backwards on this axis (mirror across, flip down). Out: carry set if none of it is on the
; screen; else r0 = the coordinate to draw at (0 to the size - 1), r7 = the size to draw, r1 =
; how far on the source starts: the pixels cut at the low end, or at the high end when the source
; runs backwards. Changes r10-r11, r13 and r8-r9 only as it puts them back (rr8, rr10).
clip_axis:
        pushw rr8
        pushw rr10
        cmp r7, #0
        br z, .skip
        cmp r11, r7             ; bigger than the screen: not a sprite 1D can draw whole
        br c, .skip
        bbs r0, #7, .neg
        cmp r0, #0              ; 256 or more: off the far side
        br nz, .skip
        cmp r1, r11
        br nc, .skip
        movw rr8, rr0           ; rr8 = coordinate + size, rr10 = the screen's size
        clr r10
        add r9, r7
        adc r8, #0
        mov r0, r1
        clr r1
        cmpw rr8, rr10
        br ule, .ok
        subw rr8, rr10          ; r9 = the cut at the high end
        sub r7, r9
        cmp r13, #0
        br z, .ok
        mov r1, r9
        br .ok
.neg:   movw rr8, rr0           ; below 0: the sprite shows from -coordinate on, if any is left
        add r9, r7
        adc r8, #0
        bbs r8, #7, .skip
        cmp r9, #0
        br z, .skip
        mov r7, r9
        clr r10
        sub r10, r1             ; the cut at the low end
        clr r0
        clr r1
        cmp r13, #0
        br nz, .ok
        mov r1, r10
.ok:    popw rr10
        popw rr8
        clrc
        ret
.skip:  popw rr10
        popw rr8
        setc
        ret

; 8F: rr0 = the table, r2 = the entries, r3 = ticks gone. Each entry of two or more frames: the
; ticks left (+13) fall by r3; each time they run out the frame (+12) moves on, back to 0 after
; the last, and they start again from +11 (at least 1).
sprites_animate_far:
        pushw rr0
        pushw rr2
        pushw rr4
        push r5
        mov r6, r3
        mov r5, r2
        movw rr2, rr0
        cmp r5, #0
        br z, .done
.entry: mov r1, 10(rr2)
        cmp r1, #2
        br c, .next
        mov r7, r6
        mov r0, 13(rr2)
        mov r4, 12(rr2)
.step:  cmp r7, #0
        br z, .store
        cmp r7, r0
        br c, .part
        sub r7, r0
        inc r4
        cmp r4, r1
        br c, .reload
        clr r4
.reload: mov r0, 11(rr2)
        cmp r0, #0
        br nz, .step
        inc r0
        br .step
.part:  sub r0, r7
.store: mov 12(rr2), r4
        mov 13(rr2), r0
.next:  addw rr2, #14
        dbnz r5, .entry
.done:  pop r5
        popw rr4
        popw rr2
        popw rr0
        clrc
        jmp ext_exit

; 90: rr0 = a sprite, rr2 = a table, r4 = the entries. Carry set if it overlaps a shown entry
; (not itself); r5 = that entry's index (r5 is kept when there is none). Coordinates are compared
; as signed words, so they must stay within -16384 to 16383.
sprites_collide_far:
        pushw rr0
        pushw rr2
        push r4
        pushw rr14
        push r5
        mov r6, @rr0
        bbs r6, #1, .none       ; hidden
        movw rr14, rr0
        clr r5                  ; the index
        cmp r4, #0
        br z, .none
.entry: cmpw rr2, rr14
        br z, .next
        mov r6, @rr2
        bbs r6, #1, .next
        movw rr0, 2(rr2)        ; across: B.x - A.x < A.w, and B.x - A.x + B.w > 0
        movw rr6, 2(rr14)
        subw rr0, rr6
        clr r6
        mov r7, 8(rr14)
        cmpw rr0, rr6
        br ge, .next
        clr r6
        mov r7, 8(rr2)
        addw rr0, rr6
        cmpw rr0, #0
        br le, .next
        movw rr0, 4(rr2)        ; down
        movw rr6, 4(rr14)
        subw rr0, rr6
        clr r6
        mov r7, 9(rr14)
        cmpw rr0, rr6
        br ge, .next
        clr r6
        mov r7, 9(rr2)
        addw rr0, rr6
        cmpw rr0, #0
        br le, .next
        addw SP, #1             ; found: r5 is the index, not the caller's
        popw rr14
        pop r4
        popw rr2
        popw rr0
        setc
        jmp ext_exit
.next:  addw rr2, #14
        inc r5
        dbnz r4, .more
.none:  pop r5
        popw rr14
        pop r4
        popw rr2
        popw rr0
        clrc
        jmp ext_exit
.more:  jmp .entry
