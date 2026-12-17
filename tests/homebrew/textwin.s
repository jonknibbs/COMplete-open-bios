; A test cart for the open BIOS's text window, services 91-94 (docs/extensions.md). Built by
; tools/carts.sh with gcs asm (the studio's assembler) and run by the scenarios tests/scenarios/
; open/textwin-*.toml. Everything it shows sits in the cart's own bank at 4000-5FFF, where the
; window's text is read through the cart's MMU2.
;
;   A  a framed window of 20 x 5 cells; wrapped text over three pages; A turns each, and A at the
;      end; B skips what is left. The result (0: the text was shown, 1: B skipped it) is
;      printed after 94, at the cursor 91 saved.
;   B  the same with the typewriter, 3 ticks a character: A shows the rest of a page at once.
;   C  93: a list of 6 in a 4-row window, starting on item 1; then a second list, which B cancels.
;      The answers are printed: the index, and C or - for cancelled or picked.

        .title "TWTEST"
        .program_id 0
        .chip 256K

BLK_A = $0300
BLK_B = $0310
BLK_C = $0320

        .bank $20
        .org $4020
entry:  cmp r2, #0
        br z, run
        ret

gfx_init:
        pushw rr6
        mov r7, #$00
        jmp $20F1
put_char:
        pushw rr6
        mov r7, #$01
        jmp $20F1
string:
        pushw rr6
        mov r7, #$05
        jmp $20F1
cursor:
        pushw rr6
        mov r7, #$10
        jmp $20F1
tw_open:
        pushw rr6
        mov r7, #$91
        jmp $20F1
tw_show:
        pushw rr6
        mov r7, #$92
        jmp $20F1
tw_choose:
        pushw rr6
        mov r7, #$93
        jmp $20F1
tw_close:
        pushw rr6
        mov r7, #$94
        jmp $20F1


; Copy 16 bytes from rr2 to rr4.
copy16: mov r6, #16
.l:     mov r0, (rr2)+
        mov (rr4)+, r0
        dbnz r6, .l
        ret

; r12 = '0' + carry.
digit_of:
        mov r12, #'0'
        br nc, .d
        inc r12
.d:     ret

run:    call gfx_init
        movw rr12, #s_head
        call string

        ; ---- A: word wrap and pages
        movw rr2, #init_a
        movw rr4, #BLK_A
        call copy16
        mov r8, #0
        mov r9, #1
        call cursor
        mov r10, #'A'
        call put_char
        movw rr0, #BLK_A
        call tw_open
        movw rr0, #BLK_A
        movw rr2, #t_a
        call tw_show
        call digit_of           ; (94 clears carry, so take it first)
        movw rr0, #BLK_A
        call tw_close
        mov r10, r12
        call put_char

        ; ---- B: the typewriter
        movw rr2, #init_b
        movw rr4, #BLK_B
        call copy16
        mov r8, #0
        mov r9, #2
        call cursor
        mov r10, #'B'
        call put_char
        movw rr0, #BLK_B
        call tw_open
        movw rr0, #BLK_B
        movw rr2, #t_b
        call tw_show
        call digit_of
        movw rr0, #BLK_B
        call tw_close
        mov r10, r12
        call put_char

        ; ---- C: a choice list, picked, then cancelled
        movw rr2, #init_c
        movw rr4, #BLK_C
        call copy16
        mov r8, #0
        mov r9, #3
        call cursor
        mov r10, #'C'
        call put_char
        movw rr0, #BLK_C
        call tw_open
        movw rr0, #BLK_C
        movw rr2, #t_list
        mov r4, #1
        call tw_choose
        mov r12, r0             ; the answer
        mov r13, #'-'
        br nc, .p
        mov r13, #'X'
.p:     movw rr0, #BLK_C
        call tw_close
        mov r10, r12
        add r10, #'0'
        call put_char
        mov r10, r13
        call put_char
        movw rr0, #BLK_C
        call tw_open
        movw rr0, #BLK_C
        movw rr2, #t_list
        mov r4, #0
        call tw_choose
        mov r12, r0
        mov r13, #'-'
        br nc, .q
        mov r13, #'X'
.q:     movw rr0, #BLK_C
        call tw_close
        mov r10, r12
        add r10, #'0'
        call put_char
        mov r10, r13
        call put_char
        mov r8, #0
        mov r9, #4
        call cursor
        movw rr12, #s_done
        call string
.end:   halt
        br .end

s_head: .db "TWTEST", 0
s_done: .db "DONE", 0
init_a: .db 40, 16, 152, 48, $0D, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
init_b: .db 40, 72, 152, 40, $0F, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
init_c: .db 40, 118, 152, 40, $01, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
t_a:    .db "The quick brown fox jumps over the lazy dog.", $0A
        .db "A new line.", $0C
        .db "Page two: Extraordinarilylongwordthatneedsbreakingattheedge, then more words follow to fill the box and force a third page.", 0
t_b:    .db "A typewriter shows one letter at a time. Press A to see the rest of the page at once.", 0
t_list: .db "Apple", 0, "Banana", 0, "Cherry", 0, "Date", 0, "Elder", 0, "Fig", 0, 0
