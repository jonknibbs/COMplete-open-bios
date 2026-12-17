; The text window, services 91-94 (docs/extensions.md): a framed box that shows text with word
; wrap, pages, a typewriter reveal and a choice list. Included in kernel bank SPRITE_BANK (the
; extension services' bank), at MMU2 (4000-5FFF), entered through ext_gate's table (sprites.s) and
; left by `jmp ext_exit` (gate.s), so a cart's interrupt handlers (which the stubs map at MMU2
; themselves) keep working. On entry the stack holds the cart's MMU2, rr6 and return address. Drawing goes through the stock services in
; bank 2 (`svc_put_char`, the rectangle fill, `svc_get_event`), so every font mode works.
;
; The block (16 bytes, the cart's), as the design gives it: +0-3 the box x, y, width, height,
; +4 style (bit 0 frame, 1 typewriter, 2 "more" mark and wait at a page's end, 3 wait at the
; text's end), +5 typewriter ticks. The rest is ours:
TW_X = 0
TW_STYLE = 4
TW_SPEED = 5
TW_SAVED_WIN = 6                ; 91 saves 0082-0085 here (4), the cursor 0080-0081 (2), 009C (1)
TW_SAVED_CUR = 10
TW_SAVED_ATTR = 12
TW_COLS = 13                    ; the text area in cells, set by every call
TW_ROWS = 14                    ; 93's answer on the way out
TW_FLAGS = 15                   ; 92: bit 0 a page break waits for the next thing drawn, bit 1 the
                                ;   line began by a wrap (a space there is dropped), bit 2 the
                                ;   typewriter was cut short. 93: the index it started on
TWF_PENDING = 1
TWF_WRAPPED = 2
TWF_FAST = 4

; What the registers hold while a service runs (the stock services keep r8-r15 and r0 of
; svc_put_char's work; everything in r0-r7 is scratch):
;   rr14 = the block, rr12 = the text, r11 = the cart's MMU2 (tw_fetch)
;   92: r8, r9 = column and row.  93: r8 = how many choices, r9 = the one on, r10 = the top one shown

; Save everything the cart has, and take the block (rr0) and the text (rr2). The cart's MMU2 is
; the byte ext_none pushed, just under what is saved here.
        .macro tw_enter
        pushw rr14
        pushw rr12
        pushw rr10
        pushw rr8
        pushw rr6
        pushw rr4
        pushw rr2
        pushw rr0
        movw rr6, SP
        mov r7, 16(rr6)
        mov r11, r7
        movw rr14, rr0
        movw rr12, rr2
        .endm

; Put the cart's registers back and leave through ext_exit (which restores MMU2 and rr6), with
; carry as op makes it.
        .macro tw_leave op
        popw rr0
        popw rr2
        popw rr4
        popw rr6
        popw rr8
        popw rr10
        popw rr12
        popw rr14
        \op
        jmp ext_exit
        .endm

tw_exit_ok:
        tw_leave clrc
tw_exit_c:
        tw_leave setc
; As the two above, with r0 = the answer in TW_ROWS (93).
tw_exit_idx_ok:
        popw rr0
        mov r0, 14(rr14)
        popw rr2
        popw rr4
        popw rr6
        popw rr8
        popw rr10
        popw rr12
        popw rr14
        clrc
        jmp ext_exit
tw_exit_idx_c:
        popw rr0
        mov r0, 14(rr14)
        popw rr2
        popw rr4
        popw rr6
        popw rr8
        popw rr10
        popw rr12
        popw rr14
        setc
        jmp ext_exit

; r0 = the byte at rr12, and rr12 + 1. The text is the cart's. In 4000-5FFF it is behind this
; code (the cart's MMU2 is r11), so that one read is done by tw_fetch_a, in bank TEXTWIN_BANK
; mapped at MMU3 for the length of the call (main.s): it puts MMU2 back to the cart's, reads, and
; puts our bank back before it returns. Text anywhere else is read as it stands.
tw_fetch:
        mov r0, r12
        and r0, #$E0
        cmp r0, #$40
        br z, .a
        mov r0, (rr12)+
        ret
.a:     push MMU3
        mov MMU3, #TEXTWIN_BANK
        call tw_fetch_a
        pop MMU3
        ret

; ---------------------------------------------------------------- 91 open window
tw_open:
        tw_enter
        movw rr0, TEXT_WIN
        movw 6(rr14), rr0
        movw rr0, TEXT_WIN + 2
        movw 8(rr14), rr0
        movw rr0, TEXT_COL
        movw 10(rr14), rr0
        mov r0, TEXT_ATTR
        mov 12(rr14), r0
        clr r0
        mov 15(rr14), r0
        call tw_bg              ; the box in the background colour
        call tw_box
        call tw_rect
        mov r0, 4(rr14)
        bbc r0, #0, .area
        call tw_frame
.area:  call tw_setwin
        clr r0
        mov TEXT_COL, r0
        mov TEXT_ROW, r0
        jmp tw_exit_ok

; ---------------------------------------------------------------- 94 close window
tw_close:
        tw_enter
        movw rr0, 6(rr14)
        movw TEXT_WIN, rr0
        movw rr0, 8(rr14)
        movw TEXT_WIN + 2, rr0
        movw rr0, 10(rr14)
        movw TEXT_COL, rr0
        mov r0, 12(rr14)
        mov TEXT_ATTR, r0
        jmp tw_exit_ok

; ---------------------------------------------------------------- 92 show text
tw_show:
        tw_enter
        call tw_input_set
        push r0                 ; the cart's mode, put back on the way out
        call tw_setwin          ; r2 = columns, r3 = rows
        clr r0
        mov TEXT_COL, r0
        mov TEXT_ROW, r0
        mov 15(rr14), r0
        clr r8
        clr r9
        cmp r2, #0
        br z, .ok
        cmp r3, #0
        br z, .ok
        call tw_clear_area
        call tw_text
        br c, .b
.ok:    pop r0
        call tw_input_restore
        jmp tw_exit_ok
.b:     pop r0
        call tw_input_restore
        jmp tw_exit_c

; The text at rr12; carry set if B ended it. r8, r9 = the column and row.
tw_text:
.next:  call tw_fetch
        cmp r0, #0
        br z, .end
        cmp r0, #$0A
        br z, .nl
        cmp r0, #$0C
        br z, .ff
        cmp r0, #$20
        br z, .space
        decw rr12               ; a word: does it fit on this line?
        call tw_wordlen         ; r4 = its length
        call tw_width           ; r5 = columns on this row
        mov r0, r8
        add r0, r4
        cmp r0, r5
        br ule, .let
        cmp r8, #0
        br z, .let              ; at the start of a line already: it is broken at the edge
        call tw_newline
.let:   call tw_fetch
        call tw_isdelim
        br z, .wend
        mov r10, r0
        call tw_emit
        br nc, .let
        ret
.wend:  decw rr12
        br .next
.nl:    call tw_newline
        mov r0, #TWF_WRAPPED
        call tw_fclr
        br .next
.ff:    call tw_page
        br nc, .next
        ret
.space: call tw_width           ; one past the edge, or at the start of a wrapped line: dropped
        cmp r8, r5
        br nc, .next
        cmp r8, #0
        br nz, .sp
        mov r0, 15(rr14)
        bbs r0, #1, .next
.sp:    mov r10, #$20
        call tw_emit
        br nc, .next
        ret
.end:   mov r0, 4(rr14)
        bbc r0, #3, .done
        jmp tw_waitmark
.done:  clrc
        ret

; r4 = the length of the word at rr12 (to 200); rr12 is left where it was.
tw_wordlen:
        clr r4
        clr r5
.l:     call tw_fetch
        inc r5
        call tw_isdelim
        br z, .d
        inc r4
        cmp r4, #200
        br nz, .l
.d:     clr r6
        mov r7, r5
        subw rr12, rr6
        ret

; Z set if r0 ends a word: 00, 0A, 0C or a space. Keeps r0.
tw_isdelim:
        cmp r0, #0
        br z, .y
        cmp r0, #$0A
        br z, .y
        cmp r0, #$0C
        br z, .y
        cmp r0, #$20
.y:     ret

; r5 = the columns on row r9: all, but one less on the last row when a mark may sit in the
; bottom-right cell (style bits 2 and 3). Changes r0.
tw_width:
        mov r5, 13(rr14)
        mov r0, 14(rr14)
        dec r0
        cmp r9, r0
        br nz, .r
        mov r0, 4(rr14)
        and r0, #$0C
        br z, .r
        dec r5
.r:     ret

; The start of the next line. On the last row nothing moves yet: a page break waits until
; something is drawn, so a text may end with a newline.
tw_newline:
        clr r8
        mov r0, 14(rr14)
        dec r0
        cmp r9, r0
        br nc, .last
        inc r9
        mov r0, #TWF_WRAPPED
        jmp tw_fset
.last:  mov r0, #TWF_WRAPPED | TWF_PENDING
        jmp tw_fset

; Draw r10 at the column r8, row r9, going to the next line first if the row is full, and turning
; the page if one waits. Carry set if B was pressed.
tw_emit:
        call tw_width
        cmp r8, r5
        br c, .fit
        call tw_newline
.fit:   mov r0, 15(rr14)
        bbc r0, #0, .draw
        push r10
        call tw_page
        pop r10
        br nc, .draw
        ret
.draw:  mov r0, #TWF_WRAPPED
        call tw_fclr
        mov TEXT_COL, r8
        mov TEXT_ROW, r9
        call svc_put_char
        inc r8
        ; the typewriter's wait
        mov r0, 4(rr14)
        bbc r0, #1, .none
        mov r0, 15(rr14)
        bbs r0, #2, .none
        mov r0, 5(rr14)
        cmp r0, #0
        br z, .none
        mov r0, TICKS
        mov r10, r0
.poll:  call tw_poll            ; carry: A or B was pressed (r0)
        br nc, .time
        cmp r0, #$8C
        br z, .cancel
        mov r0, #TWF_FAST       ; A: the rest of the page at once
        call tw_fset
        clrc
        ret
.cancel: setc
        ret
.time:  mov r0, TICKS
        sub r0, r10
        mov r1, 5(rr14)
        cmp r0, r1
        br c, .poll
.none:  clrc
        ret

; The end of a page: wait for A if the style asks, then clear the text area. Carry set if B.
tw_page:
        mov r0, 4(rr14)
        bbc r0, #2, .go
        call tw_waitmark
        br nc, .go
        ret
.go:    call tw_clear_area
        clr r8
        clr r9
        mov r0, #TWF_PENDING | TWF_WRAPPED | TWF_FAST
        call tw_fclr
        clrc
        ret

; ---------------------------------------------------------------- 93 choose
tw_choose:
        tw_enter
        call tw_input_set
        push r0                 ; the cart's mode, put back on the way out
        mov r0, r4
        mov 15(rr14), r0        ; the start (what B answers)
        call tw_setwin          ; r2 = columns, r3 = rows
        clr r8                  ; count the choices
        pushw rr12
.cnt:   call tw_fetch
        cmp r0, #0
        br z, .counted
.cs:    call tw_fetch
        cmp r0, #0
        br nz, .cs
        inc r8
        cmp r8, #250
        br nz, .cnt
.counted:
        popw rr12
        cmp r8, #0
        jmp z, .cancel
        cmp r2, #0
        jmp z, .cancel
        cmp r3, #0
        jmp z, .cancel
        mov r0, 15(rr14)
        mov r9, r0
        cmp r9, r8
        br c, .sok
        mov r9, r8
        dec r9
.sok:   clr r10                 ; the top one shown: the one on, at the bottom if it must be
        mov r0, 14(rr14)
        cmp r9, r0
        br c, .tok
        mov r10, r9
        sub r10, r0
        inc r10
.tok:   call tw_list
.loop:  call svc_get_event
        cmp r0, #$83
        br z, .up
        cmp r0, #$84
        br z, .down
        cmp r0, #$8B
        br z, .pick
        cmp r0, #$8C
        br z, .cancel
        bclr INPUT_FLAGS, #4
        br .loop
.up:    bset INPUT_FLAGS, #4    ; held, the D-pad repeats
        cmp r9, #0
        br z, .loop
        mov r2, r9
        dec r9
        cmp r9, r10
        br nc, .mv
        mov r10, r9             ; above the top: scroll
        call tw_list
        br .loop
.down:  bset INPUT_FLAGS, #4
        mov r0, r8
        dec r0
        cmp r9, r0
        br nc, .loop
        mov r2, r9
        inc r9
        mov r0, r9
        sub r0, r10
        mov r1, 14(rr14)
        cmp r0, r1
        br c, .mv
        inc r10                 ; below the bottom: scroll
        call tw_list
        br .loop
.mv:    call tw_item            ; redraw the row it left (r2) and the one it is on
        mov r2, r9
        call tw_item
        br .loop
.pick:  mov r0, r9
        mov 14(rr14), r0
        pop r0
        call tw_input_restore
        jmp tw_exit_idx_ok
.cancel: mov r0, 15(rr14)
        mov 14(rr14), r0
        pop r0
        call tw_input_restore
        jmp tw_exit_idx_c

; Clear the text area and draw the choices from the top one shown (r10) to the bottom row or the
; last choice (r8 of them).
tw_list:
        call tw_clear_area
        mov r2, r10
.l:     cmp r2, r8
        br nc, .d
        mov r0, r2
        sub r0, r10
        mov r1, 14(rr14)
        cmp r0, r1
        br nc, .d
        call tw_item
        inc r2
        br .l
.d:     ret

; Draw choice r2 on its row (r2 - r10): the row cleared, the cursor if it is the one on (r9) and
; the text from the second column, cut at the right edge. Keeps r2; changes r0, r1, r3-r7.
tw_item:
        pushw rr2
        mov r1, r2
        mov r0, r1
        sub r0, r10
        clr r6
        mov r7, r0
        mult rr6, CELL_H
        mov r3, r7
        add r3, TEXT_WIN + 1
        mov r2, TEXT_WIN
        mov r4, TEXT_WIN + 2
        mov r5, CELL_H
        call tw_bg
        call tw_rect
        mov r3, r1              ; r3 = the row, r4 = 1 if it gets the cursor
        sub r3, r10
        clr r4
        cmp r1, r9
        br nz, .nf
        inc r4
.nf:    mov r2, r1              ; skip to the choice's string
        pushw rr12
.skip:  cmp r2, #0
        br z, .at
.sk1:   call tw_fetch
        cmp r0, #0
        br nz, .sk1
        dec r2
        br .skip
.at:    mov r5, 13(rr14)
        mov r6, #1
.ch:    call tw_fetch
        cmp r0, #0
        br z, .tdone
        cmp r6, r5
        br nc, .ch              ; past the right edge: the rest is cut
        mov TEXT_COL, r6
        mov TEXT_ROW, r3
        push r10
        mov r10, r0
        call svc_put_char
        pop r10
        inc r6
        br .ch
.tdone: popw rr12
        cmp r4, #0
        br z, .out
        call tw_cursor
.out:   popw rr2
        ret

; The choice cursor: a triangle pointing right in the first cell of text row r3, of rectangles
; in the foreground colour, so it fits any font's cell. Changes r0-r7.
tw_cursor:
        clr r6
        mov r7, r3
        mult rr6, CELL_H
        mov r1, r7
        add r1, TEXT_WIN + 1    ; r1 = the row's top
        clr r7                  ; r7 = the column of the triangle drawn so far
.col:   mov r0, CELL_W          ; m = half the cell's width less one, at most half its height
        srl r0
        dec r0
        mov r4, CELL_H
        srl r4
        cmp r0, r4
        br ule, .m
        mov r0, r4
.m:     cmp r7, r0
        br nc, .done
        mov r2, TEXT_WIN        ; x = left + 1 + i
        inc r2
        add r2, r7
        mov r3, r1              ; y = top + height / 2 - m + i
        add r3, r4
        sub r3, r0
        add r3, r7
        mov r4, r0              ; height = 2 (m - i)
        sub r4, r7
        sll r4
        mov r5, #1
        call tw_fg
        call tw_rect
        inc r7
        br .col
.done:  ret

; ---------------------------------------------------------------- the "more" mark
; Show the mark in the bottom-right cell, wait for A (carry set: B), and clear the cell again.
tw_waitmark:
        call tw_mark
        call tw_waitkey
        push PS1
        call tw_markcell
        call tw_bg
        call tw_rect
        pop PS1
        ret

; r2, r3 = the pixel place of the bottom-right cell, r4, r5 = its size.
tw_markcell:
        mov r4, 13(rr14)
        dec r4
        mov r5, 14(rr14)
        dec r5
        clr r6
        mov r7, r4
        mult rr6, CELL_W
        mov r2, r7
        add r2, TEXT_WIN
        clr r6
        mov r7, r5
        mult rr6, CELL_H
        mov r3, r7
        add r3, TEXT_WIN + 1
        mov r4, CELL_W
        mov r5, CELL_H
        ret

; The mark: a triangle pointing down, of rectangles in the foreground colour, centred in the
; cell. Keeps r8-r10.
tw_mark:
        pushw rr8
        push r10
        call tw_markcell
        mov r8, r2
        mov r9, r3
        call tw_bg
        call tw_rect            ; the cell cleared
        clr r10
.row:   mov r0, CELL_W          ; k = half the cell's width less one rows, 2 (k - i) wide
        srl r0
        dec r0
        cmp r10, r0
        br nc, .done
        mov r2, r8              ; x = left + 1 + i
        add r2, r10
        inc r2
        mov r1, CELL_H          ; y = top + (height - k) / 2 + i
        sub r1, r0
        srl r1
        add r1, r9
        add r1, r10
        mov r3, r1
        mov r4, r0
        sub r4, r10
        sll r4
        mov r5, #1
        call tw_fg
        call tw_rect
        inc r10
        br .row
.done:  pop r10
        popw rr8
        ret

; ---------------------------------------------------------------- keys
; Wait for A (carry clear) or B (carry set); every other event is dropped.
tw_waitkey:
        bclr INPUT_FLAGS, #2
.w:     call svc_get_event
        cmp r0, #$8B
        br z, .a
        cmp r0, #$8C
        br nz, .w
        setc
        ret
.a:     clrc
        ret

; The next event without waiting: carry set if it is A or B (r0 says which).
tw_poll:
        bset INPUT_FLAGS, #2
        call svc_get_event
        bclr INPUT_FLAGS, #2
        cmp r0, #$8B
        br z, .yes
        cmp r0, #$8C
        br z, .yes
        clrc
        ret
.yes:   setc
        ret

; Waits take buttons and no auto-repeat: r0 = the cart's 00BD, which tw_input_restore (r0 = that)
; puts back (bits 1, 2 and 4).
tw_input_set:
        mov r0, INPUT_FLAGS
        bclr INPUT_FLAGS, #1
        bclr INPUT_FLAGS, #2
        bclr INPUT_FLAGS, #4
        ret
tw_input_restore:
        bmov BF, r0, #1
        bmov INPUT_FLAGS, #1, BF
        bmov BF, r0, #2
        bmov INPUT_FLAGS, #2, BF
        bmov BF, r0, #4
        bmov INPUT_FLAGS, #4, BF
        ret

; ---------------------------------------------------------------- drawing helpers
; Flags in the block: set the bits of r0 / clear them. Change r0, r1.
tw_fset:
        mov r1, 15(rr14)
        or r1, r0
        mov 15(rr14), r1
        ret
tw_fclr:
        com r0
        mov r1, 15(rr14)
        and r1, r0
        mov 15(rr14), r1
        ret

; r6 = the background / foreground colour (0-3). Changes r0 for the second.
tw_bg:  mov r6, TEXT_ATTR
        and r6, #3
        ret
tw_fg:  mov r6, TEXT_ATTR
        swap r6
        srl r6
        srl r6
        and r6, #3
        ret

; r2-r5 = the box's x, y, width, height.
tw_box:
        mov r2, @rr14
        mov r3, 1(rr14)
        mov r4, 2(rr14)
        mov r5, 3(rr14)
        ret

; The 1-pixel frame around the box, in the foreground colour.
tw_frame:
        call tw_fg
        call tw_box
        mov r5, #1
        call tw_rect            ; top
        call tw_box
        add r3, r5
        dec r3
        mov r5, #1
        call tw_rect            ; bottom
        call tw_box
        mov r4, #1
        call tw_rect            ; left
        call tw_box
        add r2, r4
        dec r2
        mov r4, #1
        jmp tw_rect             ; right

; Fill x r2, y r3, width r4, height r5 with colour r6 on the page the character services draw on
; (0206). Keeps r1-r7 and everything else; changes r0.
tw_rect:
        pushw rr8
        pushw rr10
        pushw rr12
        mov r8, r2
        mov r9, r3
        mov r10, r4
        mov r11, r5
        mov r12, r6
        clr r13
        mov r0, PAGE_BOOK
        cmp r0, #0
        br z, .p
        inc r13
.p:     call fill_rect_checked
        popw rr12
        popw rr10
        popw rr8
        ret

; The text area in the background colour.
tw_clear_area:
        mov r2, TEXT_WIN
        mov r3, TEXT_WIN + 1
        mov r4, TEXT_WIN + 2
        mov r5, TEXT_WIN + 3
        call tw_bg
        jmp tw_rect

; Set the text window (0082-0085) to the block's text area, whole cells inside the frame and its
; gap, and keep its size in cells in TW_COLS and TW_ROWS. r2 = columns, r3 = rows.
tw_setwin:
        mov r1, 4(rr14)
        and r1, #1
        sll r1                  ; r1 = the margin: 2 with a frame
        mov r0, @rr14
        add r0, r1
        mov TEXT_WIN, r0
        mov r0, 1(rr14)
        add r0, r1
        mov TEXT_WIN + 1, r0
        mov r5, 2(rr14)
        mov r7, CELL_W
        call tw_cells
        mov 13(rr14), r5
        mov r2, r5
        clr r6
        mov r7, r5
        mult rr6, CELL_W
        mov r0, r7
        mov TEXT_WIN + 2, r0
        mov r5, 3(rr14)
        mov r7, CELL_H
        call tw_cells
        mov 14(rr14), r5
        mov r3, r5
        clr r6
        mov r7, r5
        mult rr6, CELL_H
        mov r0, r7
        mov TEXT_WIN + 3, r0
        ret
; r5 = (r5 - 2 x r1) div r7, 0 if r5 is smaller than 2 x r1 or r7 is 0.
tw_cells:
        sub r5, r1
        br c, .z
        sub r5, r1
        br c, .z
        jmp quot
.z:     clr r5
        ret
