; Text: the character services, the text window and cursor, fonts (spec section 6, Text).
;
; A glyph is one DMA from the font sheet (FONT_BANK) to a page, with DMPL set for that one DMA
; so glyph pen 0 draws the background colour and pen 3 the foreground (swapped for inverse).

; Timing parity (docs/plan.md phase 5): cycles added so the costs scale as the console's
; (spec, Text, Timing; conformance/01-0C): per inverse character, per wrap, per character
; at a cell, and per single-character call.
INV_PAD = 198
WRAP_PAD = 0
CELL_PAD = 151
PUT_PAD = 30
CUR_PAD = 78             ; the cursor (0D, 0E, 5A, 67, 68)
CUR_RPAD = 20
CUR_ON_PAD = 15
CUR_OFF_PAD = 15
BLINK_SET_PAD = 34
BLINK_BLOCK_PAD = 16
BLINK_OFF_PAD = 17

; ---------------------------------------------------------------- the glyph engine
; Draw character r2 with its top-left pixel at column r0, row r1 of page r3 (0 or other = 1);
; r4 = 0 normal, else inverse. Keeps every register.
glyph_at:
        pushw rr0
        pushw rr2
        pushw rr6
        call glyph_core
        popw rr6
        popw rr2
        popw rr0
        ret

; glyph_at's work: keeps r4, r5 and r8-r15; changes r0-r3, r6, r7.
glyph_core:
        push DMPL
        mov DMY2, r0
        mov DMX2, r1
        clr r0
        cmp r3, #0
        br z, .page
        mov r0, #3
.page:  mov DMVP, r0
        call glyph_src
        mov DMY1, r0
        mov DMX1, r1
        mov r0, CELL_W
        dec r0
        mov DMDY, r0
        mov r0, CELL_H
        dec r0
        mov DMDX, r0
        mov DMBR, FONT_BANK
        mov r0, TEXT_ATTR       ; r0 = F in bits 6-7 (pen 3), r1 = B in bits 0-1 (pen 0)
        mov r1, r0
        and r0, #$C0
        and r1, #3
        mov r3, #$83            ; opaque
        cmp r4, #0
        br nz, .inverse
        cmp r1, #0              ; transparent only if 0093 bit 0 is clear and B = 0
        br nz, .pal
        bbs BLIT_DMC, #0, .pal
        mov r3, #$82
        br .pal
.inverse:
        cyc INV_PAD             ; timing parity: an inverse character costs more (spec, Text)
        mov r2, r0              ; pen 3 = B, pen 0 = F
        mov r0, r1
        swap r0
        sll r0
        sll r0
        mov r1, r2
        swap r1
        srl r1
        srl r1
.pal:   mov r2, DMPL
        and r2, #$3C
        or r2, r0
        or r2, r1
        mov DMPL, r2
        mov r0, r3
        call dma_run
        mov NEXT_CELL, CELL_H   ; 009A is left holding the cell height
        pop DMPL
        ret

; Where character r2 is on the font sheet: r0 = line, r1 = position. Changes r2, r6, r7.
glyph_src:
        mov r0, FONT_MODE
        cmp r0, #3
        br nc, .cart
        cmp r0, #2
        br nz, .builtin
        call mode2_index
.builtin:                       ; 32 a line pair of 8 high cells, or 16 of 16
        mov r1, r2
        mov r0, r2
        swap r0
        cmp CELL_H, #9
        br nc, .tall
        and r1, #31
        sll r1
        sll r1
        sll r1
        srl r0
        and r0, #7
        br .line
.tall:  and r1, #15
        swap r1
        and r0, #15
.line:  clr r6                  ; line = base + w x (c div N)
        mov r7, r0
        mult rr6, CELL_W
        mov r0, FONT_LAYOUT
        add r0, r7
        ret
.cart:  mov r0, FONT_FIRST      ; i = c - first code
        sub r2, r0
        mov r0, r2
        mov r1, r2
        swap r1
        cmp CELL_W, #9
        br nc, .wide
        and r0, #31             ; line = 8 x (i mod 32)
        sll r0
        sll r0
        sll r0
        srl r1
        and r1, #7
        br .pos
.wide:  and r0, #15             ; line = 16 x (i mod 16)
        swap r0
        and r1, #15
.pos:   clr r6                  ; position = base + h x (i div N)
        mov r7, r1
        mult rr6, CELL_H
        mov r1, FONT_LAYOUT
        add r1, r7
        ret

; Mode 2's glyph index of code r2, in r2.
mode2_index:
        cmp r2, #$20
        br nz, .code
        mov r2, #$3E
        ret
.code:  cmp r2, #$3A
        br c, .digit
        cmp r2, #$5B
        br c, .upper
        sub r2, #6
.upper: sub r2, #7
.digit: sub r2, #$30
        ret

; ---------------------------------------------------------------- cells
; Cell column r0, row r1 to pixel offsets r0, r1 (no origin). Changes r6, r7.
cell_pixel:
        clr r6
        mov r7, r0
        mult rr6, CELL_W
        mov r0, r7
        clr r6
        mov r7, r1
        mult rr6, CELL_H
        mov r1, r7
        ret

; The text cursor in pixels: r0 = column, r1 = row. Changes r6, r7.
cursor_pixel:
        clr r6
        mov r7, TEXT_COL
        mult rr6, CELL_W
        mov r0, r7
        add r0, TEXT_WIN
        clr r6
        mov r7, TEXT_ROW
        mult rr6, CELL_H
        mov r1, r7
        add r1, TEXT_WIN + 1
        ret

; Advance cell r0, r1 in a window r2 x r3 pixels wide and high: next column, wrapping to the
; next row at exactly W div w, and staying on the last row at exactly H div h (x div 0 = 0).
; Keeps r2-r7.
advance:
        pushw rr2
        pushw rr6
        call advance_core
        popw rr6
        popw rr2
        ret

; r5 = r5 div r7 (0 if r7 is 0). Changes r4, r6.
quot:   clr r4
        cmp r7, #0
        br z, .zero
        div rr4, rr6
        ret
.zero:  clr r5
        ret

; advance's work: changes r2, r3, r6, r7. q = W div w exactly when q w <= W < q w + w.
advance_core:
        inc r0
        mov r7, r0
        cmp CELL_W, #0
        br z, .w0
        clr r6
        mult rr6, CELL_W        ; (column + 1) x w
        cmp r6, #0
        br nz, .done
        cmp r2, r7
        br ult, .done
        sub r2, r7
        cmp r2, CELL_W
        br uge, .done
.wrap:  cyc WRAP_PAD            ; timing parity: a wrap costs more (spec, Text)
        clr r0
        inc r1
        mov r7, r1
        cmp CELL_H, #0
        br z, .h0
        clr r6
        mult rr6, CELL_H        ; (row + 1) x h
        cmp r6, #0
        br nz, .done
        cmp r3, r7
        br ult, .done
        sub r3, r7
        cmp r3, CELL_H
        br uge, .done
.last:  dec r1
.done:  ret
.w0:    cmp r0, #0
        br z, .wrap
        ret
.h0:    cmp r1, #0
        br z, .last
        ret

; Draw r2 (r4 = inverse) at the text cursor on the drawing page (0206), then advance the
; cursor. Keeps r4, r5, r8-r15; changes r0-r3, r6, r7.
cursor_put:
        call cursor_pixel
        mov r3, PAGE_BOOK
        call glyph_core
        mov r0, TEXT_COL
        mov r1, TEXT_ROW
        mov r2, TEXT_WIN + 2
        mov r3, TEXT_WIN + 3
        call advance_core
        mov TEXT_COL, r0
        mov TEXT_ROW, r1
        bclr TEXT_FLAGS, #6
        ret

; Draw r2 (r4 = inverse) at the screen cell in 009A-009B on the drawing page; 009A-009B
; become the next cell. Keeps r4, r5, r8-r15; changes r0-r3, r6, r7.
cell_put:
        cyc CELL_PAD            ; timing parity: a character at a cell costs more (spec, Text)
        movw TEXT_SAVE, TEXT_WIN        ; the window and cursor into 008B-0090
        movw TEXT_SAVE + 2, TEXT_WIN + 2
        movw TEXT_SAVE + 4, TEXT_COL
        mov r0, NEXT_CELL
        mov r1, NEXT_CELL + 1
        pushw rr0
        call cell_pixel
        mov r3, PAGE_BOOK
        call glyph_core
        popw rr0
        movw rr2, #$C8A0
        call advance_core
        mov NEXT_CELL, r0
        mov NEXT_CELL + 1, r1
        bclr TEXT_FLAGS, #6
        ret

; ---------------------------------------------------------------- 01-0C, 2A, 2B
; 01, 02: character r10 at the cursor (02 inverse).
svc_put_char:
        mov TEXT_SCRATCH + 1, #1
        pushw rr4
        clr r4
        br put_char
svc_put_char_inv:
        mov TEXT_SCRATCH + 2, #1
        pushw rr4
        mov r4, #1
put_char:
        cyc PUT_PAD             ; timing parity
        mov TEXT_SCRATCH, #1
        pushw rr0
        pushw rr2
        pushw rr6
        mov r2, r10
        call cursor_put
put_done:
        popw rr6
        popw rr2
        popw rr0
        popw rr4
        ret

; 03, 04: character r10 at screen cell r8, r9 (04 inverse).
svc_put_cell:
        mov TEXT_SCRATCH + 3, #1
        pushw rr4
        clr r4
        br put_cell
svc_put_cell_inv:
        mov TEXT_SCRATCH + 4, #1
        pushw rr4
        mov r4, #1
put_cell:
        cyc PUT_PAD             ; timing parity
        mov TEXT_SCRATCH, #1
        pushw rr0
        pushw rr2
        pushw rr6
        mov NEXT_CELL, r8
        mov NEXT_CELL + 1, r9
        mov r2, r10
        call cell_put
        br put_done

; 05-0C: strings. r4 = inverse, r5 bit 0 = length in r14, bit 1 = at screen cell r8, r9.
svc_string:
        pushw rr4
        movw rr4, #$0000
        br string
svc_string_n:
        pushw rr4
        movw rr4, #$0001
        br string
svc_string_inv:
        pushw rr4
        movw rr4, #$0100
        br string
svc_string_n_inv:
        pushw rr4
        movw rr4, #$0101
        br string
svc_string_cell:
        pushw rr4
        movw rr4, #$0002
        br string
svc_string_cell_n:
        pushw rr4
        movw rr4, #$0003
        br string
svc_string_cell_inv:
        pushw rr4
        movw rr4, #$0102
        br string
svc_string_cell_n_inv:
        pushw rr4
        movw rr4, #$0103
string:
        pushw rr0
        pushw rr2
        pushw rr6
        mov r2, #$FF            ; characters left: FF = until the 00
        bbc r5, #0, .left
        cmp r14, #0
        br z, .left
        mov r2, r14
.left:  mov TEXT_LEFT, r2
        bset TEXT_FLAGS, #6     ; stays set if nothing is drawn
        movw rr14, rr12         ; rr14 reads the string and ends past the last byte read
        bbc r5, #1, .loop
        mov NEXT_CELL, r8       ; 009A-009B start as the first cell
        mov NEXT_CELL + 1, r9
.loop:  mov r3, TEXT_LEFT
        cmp r3, #0
        br z, .end
        mov r2, (rr14)+
        cmp r2, #0
        br z, .end
        bbs r5, #1, .cell
        call cursor_put
        br .count
.cell:  call cell_put
.count: mov r3, TEXT_LEFT
        cmp r3, #$FF
        br z, .loop
        dec r3
        mov TEXT_LEFT, r3
        br .loop
.end:   popw rr6
        popw rr2
        popw rr0
        popw rr4
        ret

; 2A: character r10 with its top-left pixel at column r8, row r9 of the shown page.
svc_put_pixel:
        call spin
        .db 21
        pushw rr0
        pushw rr2
        push r4
        movw rr0, rr8
        mov r2, r10
        mov r3, SHOWN_PAGE
        clr r4
        call glyph_at
        bset TEXT_FLAGS, #6
        mov r8, TEXT_ATTR       ; r8, r9 come back as the colours
        mov r9, r8
        and r9, #3
        pop r4
        popw rr2
        popw rr0
        ret

; 2B: advance the cursor without drawing.
svc_skip_cell:
        mov TEXT_SCRATCH, #1
        mov TEXT_SCRATCH + 1, #1
        pushw rr0
        pushw rr2
        mov r0, TEXT_COL
        mov r1, TEXT_ROW
        mov r2, TEXT_WIN + 2
        mov r3, TEXT_WIN + 3
        call advance
        mov TEXT_COL, r0
        mov TEXT_ROW, r1
        bclr TEXT_FLAGS, #6
        popw rr2
        popw rr0
        ret

; ---------------------------------------------------------------- clears, 12-17
; Fill r8, r9, r10 x r11 with colour 0 on the shown page (skipped if empty). Changes r12, r13.
clear_shown:
        mov NEXT_CELL, DMPL     ; 009A is left holding DMPL
        clr r12
        mov r13, SHOWN_PAGE
        jmp fill_rect_checked

; r8-r11 = the rest of the cursor's row: from the cursor to the window's right edge, one
; cell high. Changes r6, r7.
rest_of_row:
        pushw rr0
        call cursor_pixel
        mov r8, r0
        mov r9, r1
        mov r10, TEXT_WIN + 2
        sub r0, TEXT_WIN
        sub r10, r0
        mov r11, CELL_H
        popw rr0
        ret

; 13: clear text row r8 of the window.
svc_clear_line:
        call spin
        .db 4
        bset TEXT_FLAGS, #6
        pushw rr12
        pushw rr6
        call text_row_rect
        br clear_done

; r8-r11 = text row r8 of the window. Changes r6, r7.
text_row_rect:
        clr r6
        mov r7, r8
        mult rr6, CELL_H
        mov r9, TEXT_WIN + 1
        add r9, r7
        mov r8, TEXT_WIN
        mov r10, TEXT_WIN + 2
        mov r11, CELL_H
        ret

; 15: clear the window.
svc_clear_window:
        call spin
        .db 5
        bset TEXT_FLAGS, #6
        pushw rr12
        pushw rr6
        movw rr8, TEXT_WIN
        movw rr10, TEXT_WIN + 2
        br clear_done

clear_done:
        call clear_shown
        popw rr6
        popw rr12
        ret

; 17: clear the shown page to colour 0.
svc_clear_shown:
        bset TEXT_FLAGS, #6
        mov NEXT_CELL, DMPL
        pushw rr12
        clr r12
        mov r13, SHOWN_PAGE
        call fill_page
        popw rr12
        ret

; ---------------------------------------------------------------- fonts
; 18: font mode r8. Modes 0-2 are on the built-in sheet; 3 and up copy the descriptor 1A
; registered (read with MMU2 set to the bank saved with it).
svc_font_mode:
        pad 4                  ; timing parity (conformance/18)
        call font_mode
        bset TEXT_FLAGS, #6
        ret
font_mode:
        pushw rr0
        pushw rr2
        mov FONT_MODE, r8
        cmp r8, #3
        br nc, .cart
        mov r0, #8              ; mode 0: 8 x 8 on line 00
        mov r1, #8
        clr r2
        cmp r8, #1
        br c, .set
        mov r1, #16             ; mode 1: 8 x 16 on line 40
        mov r2, #$40
        cmp r8, #2
        br c, .set
        mov r0, #16             ; mode 2: 16 x 16 on line C0
        mov r2, #$C0
.set:   mov CELL_W, r0
        mov CELL_H, r1
        mov FONT_LAYOUT, r2
        mov FONT_BANK, #6
        br .out
.cart:  clr r2                  ; rr2 = the table entry
        mov r3, r8
        sub r3, #3
        mult rr2, #3
        addw rr2, #FONT_TABLE
        push MMU2
        movw rr0, @rr2
        mov r2, 2(rr2)
        mov MMU2, r2
        mov r2, (rr0)+
        mov CELL_W, r2
        mov r2, (rr0)+
        mov CELL_H, r2
        mov r2, (rr0)+
        mov FONT_BANK, r2
        mov r2, (rr0)+
        mov FONT_LAYOUT, r2
        mov r2, @rr0
        mov FONT_FIRST, r2
        pop MMU2
.out:   popw rr2
        popw rr0
        clrc
        ret

; 1A: register the descriptor at rr10 (and the bank at MMU2) for font mode r8.
svc_font_register:
        pad 4                  ; timing parity (conformance/1a)
        pushw rr0
        push r2
        clr r0
        mov r1, r8
        sub r1, #3
        mult rr0, #3
        clr r0                  ; the offset wraps at 256
        addw rr0, #FONT_TABLE
        mov r2, r10
        mov (rr0)+, r2
        mov r2, r11
        mov (rr0)+, r2
        mov r2, MMU2
        mov @rr0, r2
        bset TEXT_FLAGS, #6
        pop r2
        popw rr0
        ret

; 5F: in font mode 2, code r2 becomes its mode-2 glyph index.
svc_mode2_code:
        cmp FONT_MODE, #2
        br nz, .no
        jmp mode2_index
.no:    ret

; ---------------------------------------------------------------- text state
; 0F: r8 != 0 sets 009D bit 7 (underscore cursor), else clears it.
svc_text_flag:
        cmp r8, #0
        br z, .clr
        bset TEXT_FLAGS, #7
        ret
.clr:   bclr TEXT_FLAGS, #7
        ret

; 10: cursor to column r8, row r9.
svc_cursor:
        mov TEXT_COL, r8
        mov TEXT_ROW, r9
        bclr TEXT_FLAGS, #6
        ret

; 2D: background colour: 009C bits 0-1 = r8 (not masked).
svc_text_back:
        and TEXT_ATTR, #$FC
        or TEXT_ATTR, r8
        ret

; 59: the text cursor in pixels: r1 = column, r0 = row (8-bit arithmetic). r6 is left with
; the high byte of row x cell height and r7 with the new r0.
svc_cell_to_pixel:
        clr r6
        mov r7, TEXT_COL
        mult rr6, CELL_W
        mov r1, r7
        add r1, TEXT_WIN
        clr r6
        mov r7, TEXT_ROW
        mult rr6, CELL_H
        add r7, TEXT_WIN + 1
        mov r0, r7
        ret

; ---------------------------------------------------------------- the cursor
; The cell under the cursor is kept on page 1 at column 168, row 128.
; 68: save the cell at the cursor (page 0) there. 67: copy it back. Keep every register.
svc_cursor_save:
        cyc CUR_PAD             ; timing parity (conformance/67, 68); 5A's blink calls the entries
cursor_save_raw:                ;   below without it (its far2.s entry adds the pad: the tick's
        push r0                 ;   blink, spec 3.2, costs 5A's body without it)
        mov r0, #2
        br cursor_copy
svc_cursor_restore:
        cyc CUR_PAD
cursor_restore_raw:
        push r0
        mov r0, #1
cursor_copy:                    ; r0 = DMVP: 2 saves, 1 restores
        pushw rr6
        pushw rr2
        push r1
        mov DMVP, r0
        mov r2, r0
        call cursor_pixel
        mov r6, #168
        mov r7, #128
        bbs r2, #0, .restore
        mov DMY1, r0
        mov DMX1, r1
        mov DMY2, r6
        mov DMX2, r7
        br .size
.restore:
        cyc CUR_RPAD
        mov DMY1, r6
        mov DMX1, r7
        mov DMY2, r0
        mov DMX2, r1
.size:  mov r0, CELL_W
        dec r0
        mov DMDY, r0
        mov r0, CELL_H
        dec r0
        mov DMDX, r0
        mov r0, #$81
        call dma_run
        pop r1
        popw rr2
        popw rr6
        pop r0
        ret

; 0D, and 0E and 5A with the cursor on, run in kernel bank 5 (far2.s, the cursor); with the
; cursor off, 0E and 5A return at once from here.
svc_cursor_off:
cursor_off:
        bbs TEXT_FLAGS, #5, svc_cursor_off_on
        ret
svc_cursor_blink:
        bbs TEXT_FLAGS, #5, svc_blink_on
        pad 11                  ; timing parity
        ret
