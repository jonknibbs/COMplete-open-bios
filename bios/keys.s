; The on-screen keyboard the Terminal and the Board share (docs/apps.md, "Terminal"). In kernel
; bank 3, so an app in any bank can call it, with the shell's other helpers (menu.s).
;
; Four rows of 13 keys on touch rows 6-9 of page 0 (y 96-159): digits, letters, some
; punctuation, SH (the next key shifted: capitals and more symbols), BS, RT and SP. Keys are
; numbered 0-51, row by row. Codes: 01 shift, 08 delete, 0D return, the rest as typed.

KB_SHIFT = $0328                ; 1: the next key is shifted
KB_HI = $0329                   ; the key drawn highlighted (the D-pad's choice), FF none

; Draw the keyboard, with the shift state and the highlight as they are.
kb_draw:
        clr r8                  ; the gaps between keys in ink
        mov r9, #96
        mov r10, #200
        mov r11, #64
        mov r12, #INK
        clr r13
        call fill_rect
        clr r1                  ; key
.k:     call kb_draw_key
        inc r1
        cmp r1, #52
        br nz, .k
        ret

; Draw key r1 (0-51) alone, over what is there: the same as in kb_draw. Keeps r1.
kb_draw_key:
        mov r6, #INK            ; the label's ink and paper, and the key's colour
        mov r7, #1
        mov r12, #1
        mov r0, KB_HI
        cmp r0, r1
        br nz, .row0
        mov r6, #PAPER          ; the highlighted key: inverted
        mov r7, #INK
        mov r12, #INK
.row0:  clr r2                  ; r2 = row, r3 = column
        mov r3, r1
.row:   cmp r3, #13
        br c, .cell
        sub r3, #13
        inc r2
        br .row
.cell:  clr r14
        mov r15, r3
        mov r0, kb_key_x(rr14)
        mov r8, r0
        inc r8
        addw rr14, #1
        mov r0, kb_key_x(rr14)
        mov r10, r0
        sub r10, r8
        mov r9, r2
        swap r9
        add r9, #97
        mov r11, #14
        call box
        mov r4, r8              ; its label
        mov r5, r9
        add r5, #3
        call kb_code
        cmp r0, #$20
        br c, .special
        cmp r0, #' '
        br z, .special
        add r4, #4
        call draw_char
        br .next
.special:
        add r4, #1
        movw rr12, #str_kb_bs
        cmp r0, #8
        br z, .s
        movw rr12, #str_kb_rt
        cmp r0, #$0D
        br z, .s
        movw rr12, #str_kb_sp
        cmp r0, #' '
        br z, .s
        movw rr12, #str_kb_sh
        mov r0, KB_SHIFT
        cmp r0, #0
        br z, .s
        mov r6, #1              ; shift on: inverted
        mov r7, #INK
.s:     call draw_string
.next:  ret

; r0 = key r1's code, shifted if shift is on.
kb_code:
        clr r14
        mov r15, r1
        mov r0, KB_SHIFT
        cmp r0, #0
        br nz, .sh
        mov r0, kb_keys(rr14)
        ret
.sh:    mov r0, kb_keys_shift(rr14)
        ret

; Key r0 (0-51) pressed: r0 = its code, or 00 if it was SH (the shift is toggled and the
; keyboard redrawn). Any other key ends the shift (redrawn too).
kb_press:
        mov r1, r0
        call kb_code
        cmp r0, #1
        br nz, .key
        mov r0, KB_SHIFT
        xor r0, #1
        mov KB_SHIFT, r0
        call kb_draw
        clr r0
        ret
.key:   push r0
        mov r0, KB_SHIFT
        cmp r0, #0
        br z, .done
        clr r0
        mov KB_SHIFT, r0
        call kb_draw
.done:  pop r0
        ret

; Each key column's left edge (13 columns of about 15.4 pixels, as the touch cells), and 200.
kb_key_x:
        .db 0, 15, 30, 46, 61, 76, 92, 107, 123, 138, 153, 169, 184, 200
kb_keys:
        .db "1234567890-=", 8
        .db "qwertyuiop@./"
        .db "asdfghjkl:", $3B, $27, $0D
        .db 1, "zxcvbnm,?!", " ", " "
kb_keys_shift:
        .db "!", $22, "#$%^&*()_+", 8
        .db "QWERTYUIOP[]", $5C
        .db "ASDFGHJKL<>|", $0D
        .db 1, "ZXCVBNM~`-", " ", " "

str_kb_bs:      .db "BS", 0
str_kb_rt:      .db "RT", 0
str_kb_sp:      .db "SP", 0
str_kb_sh:      .db "SH", 0
