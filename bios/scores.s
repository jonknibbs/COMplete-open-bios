; High scores: an app of the open BIOS (docs/apps.md). Two pages: the carts' scores, read from
; the save records the way spec 1.7 ("High scores") says the console's list reads them, with
; what the open BIOS knows besides (when each game last ran, its score before, which game a new
; one would push out); and the open BIOS's own games' top 5. It never writes a save record.
; A goes online (online.s): it sends the scores and shows the world's best of each game.
; Kernel bank SCORES_BANK at MMU3 (6000-7FFF), with the shell's bank 3 at MMU4 (menu.s helpers).

SC = $0310                      ; state, after the shell's SH bytes
SC_PAGE = SC + 0                ; 0 carts, 1 Mines
SC_SEL = SC + 1                 ; the selected row on the carts' page
SC_COUNT = SC + 2               ; rows on the carts' page
SC_ROWS = $022C                 ; each row's record number (0-9), after MUS
SC_TEXT = $0236                 ; a score's text, 9 bytes, 00-padded, and a 00
        .if SC_ROWS < MUS_END
        .error "SC_ROWS runs into the menu music's RAM (MUS, defs.s), which plays on in the apps"
        .endif
SC_PAGES = 2

scores: call stop_refresh
        call hs_init
        clr r0
        mov SC_PAGE, r0
        mov SC_SEL, r0
        call sc_rows
.draw:  call sc_draw
.loop:  clr r0                  ; no auto-repeat (docs/apps.md)
        call next_event_with
        cmp r0, #$8C            ; B or Menu: back to the apps
        jmp z, .quit
        cmp r0, #$87
        br z, .quit
        cmp r0, #EV_POWER
        br z, .power
        cmp r0, #$8B            ; A: online
        jmp z, .online
        cmp r0, #$85            ; Left / Right: the other page
        br z, .page
        cmp r0, #$86
        br z, .page
        cmp r0, #$83
        br z, .up
        cmp r0, #$84
        br z, .down
        br nc, .loop
        cmp r0, #9 * 13 + 1     ; a touch on the help line: the other page
        br c, .loop
.page:  mov r0, SC_PAGE
        inc r0
        cmp r0, #SC_PAGES
        br nz, .p
        clr r0
.p:     mov SC_PAGE, r0
        br .draw
.up:    mov r0, SC_SEL
        cmp r0, #0
        br z, .loop
        dec r0
        br .sel
.down:  mov r0, SC_SEL
        inc r0
        mov r1, SC_COUNT
        cmp r0, r1
        br nc, .loop
.sel:   mov SC_SEL, r0
        mov r0, SC_PAGE
        cmp r0, #0
        br nz, .loop
        call sc_draw_carts      ; just the rows and the detail: no flicker
        br .loop
.online:
        call sc_online          ; r0: how it was left (B, Menu or Power)
        cmp r0, #$87
        br z, .quit
        cmp r0, #EV_POWER
        jmp nz, .draw
.power: call sc_seen
        call svc_power_off
        jmp .draw
.quit:  call sc_seen
        jmp apps_back

; SC_ROWS, SC_COUNT: the listed records (spec 1.7): from the first, stopping at the first
; free one, skipping those whose byte +2 isn't 00.
sc_rows:
        movw rr2, #RECORDS
        clr r1                  ; record
        clr r5                  ; rows
.rec:   movw rr6, @rr2
        cmpw rr6, #0
        br z, .done
        mov r0, 2(rr2)
        cmp r0, #0
        br nz, .next
        clr r14
        mov r15, r5
        mov SC_ROWS(rr14), r1
        inc r5
.next:  addw rr2, #RECORD_SIZE
        inc r1
        cmp r1, #RECORD_COUNT
        br nz, .rec
.done:  mov SC_COUNT, r5
        ret

; rr2 = row r0's record.
sc_record:
        push r0
        clr r14
        mov r15, r0
        mov r3, SC_ROWS(rr14)
        clr r2
        mult rr2, #RECORD_SIZE
        addw rr2, #RECORDS
        pop r0
        ret

; rr8 = the score-table entry of game id rr10; Z clear if it has one, set if none. Changes r0
; and r1.
sc_entry:
        push r3
        movw rr8, #HS_GAMES
        mov r3, #HS_GAME_COUNT
.e:     movw rr0, @rr8
        cmpw rr0, rr10
        br z, .found
        addw rr8, #HS_GAME_SIZE
        dbnz r3, .e
.found: cmp r3, #0
        pop r3
        ret

; SC_TEXT = the score text of the record at rr2 (spec 1.7): after the first 01 in its first 12
; data bytes, else from +0F; up to the first 00 and at most 9 characters; 00 after it. Changes
; r0 and r1.
sc_score:
        pushw rr8
        pushw rr10
        push r12
        movw rr8, rr2
        addw rr8, #3
        mov r1, #12
.find:  mov r0, (rr8)+
        cmp r0, #1
        br z, .from
        dbnz r1, .find
        movw rr8, rr2
        addw rr8, #$0F
.from:  movw rr10, #SC_TEXT
        mov r1, #9
        clr r12                 ; 1 once the 00 is passed
.c:     mov r0, (rr8)+
        cmp r0, #0
        br nz, .keep
        mov r12, #1
.keep:  cmp r12, #0
        br z, .put
        clr r0
.put:   mov (rr10)+, r0
        dbnz r1, .c
        clr r0                  ; so that it ends even at 9 characters
        mov (rr10)+, r0
        pop r12
        popw rr10
        popw rr8
        ret

; Z set if the seen text of entry rr8 equals SC_TEXT. Changes r0 and r1.
sc_same:
        pushw rr8
        pushw rr10
        push r2
        movw rr10, #SC_TEXT
        addw rr8, #HS_G_SEEN
        mov r1, #9
.c:     mov r0, (rr8)+
        mov r2, (rr10)+
        cmp r0, r2
        br nz, .out
        dbnz r1, .c
        cmp r1, #0              ; Z
.out:   pop r2
        popw rr10
        popw rr8
        ret

; Leaving: each listed game's score is now seen; one that changed keeps the one before it.
sc_seen:
        mov r0, SC_COUNT
        cmp r0, #0
        br z, .done
        clr r0
.row:   push r0
        call sc_record
        call sc_score
        movw rr10, @rr2
        call sc_entry
        br z, .next
        call sc_same
        br z, .next
        movw rr10, rr8          ; the seen text becomes the one before, the new one is seen
        addw rr10, #HS_G_SEEN
        mov r1, #9
.was:   mov r0, @rr10
        mov 9(rr10), r0
        addw rr10, #1
        dbnz r1, .was
        movw rr10, rr8
        addw rr10, #HS_G_SEEN
        movw rr12, #SC_TEXT
        mov r1, #9
.seen:  mov r0, (rr12)+
        mov (rr10)+, r0
        dbnz r1, .seen
.next:  pop r0
        inc r0
        mov r1, SC_COUNT
        cmp r0, r1
        br nz, .row
.done:  ret

; ---------------------------------------------------------------- drawing
sc_draw:
        movw rr12, #str_sc_carts
        mov r0, SC_PAGE
        cmp r0, #0
        br z, .t
        movw rr12, #str_sc_mines
.t:     call screen
        movw rr12, #str_sc_help
        call help
        mov r0, SC_PAGE
        cmp r0, #0
        jmp nz, sc_draw_mines
; The carts' page: a row per listed record (marker, name, score, NEW), and the detail of the
; selected one above the help line.
sc_draw_carts:
        mov r6, #INK
        mov r7, #PAPER
        mov r0, SC_COUNT
        cmp r0, #0
        br nz, .rows
        mov r4, #40
        mov r5, #72
        movw rr12, #str_sc_none
        jmp draw_string
.rows:  clr r0
        mov r5, #20
.row:   push r0
        call sc_record
        mov r8, #0              ; clear the row
        mov r9, r5
        mov r10, #200
        mov r11, #8
        clr r12
        call box
        mov r4, #2
        mov r1, r0
        mov r0, #' '
        mov r6, SC_SEL
        cmp r6, r1
        br nz, .m
        mov r0, #'>'
.m:     mov r6, #INK
        call draw_char
        mov r4, #10             ; the name: to the first 01 or 00, at most 12 characters
        movw rr12, rr2
        addw rr12, #3
        mov r1, #12
.n:     mov r0, (rr12)+
        cmp r0, #2
        br c, .score
        call draw_char
        add r4, #6
        dbnz r1, .n
.score: call sc_score           ; right-aligned in 9 characters from x 88
        clr r1
        movw rr12, #SC_TEXT
.len:   mov r0, (rr12)+
        cmp r0, #0
        br z, .lend
        inc r1
        cmp r1, #9
        br nz, .len
.lend:  mov r0, #9
        sub r0, r1
        mov r4, r0
        add r4, r0
        add r4, r0
        add r4, r4              ; 6 per space
        add r4, #88
        movw rr12, #SC_TEXT
        call draw_string
        movw rr10, @rr2         ; NEW: it changed since the page was last left
        call sc_entry
        br z, .nextrow
        call sc_same
        br z, .nextrow
        mov r4, #154
        movw rr12, #str_sc_new
        call draw_string
.nextrow:
        pop r0
        add r5, #12
        inc r0
        mov r1, SC_COUNT
        cmp r0, r1
        jmp nz, .row
; The selected game: when it last ran, its score before this one, and NEXT OUT if all ten
; records are in use and it is the last (4C would give its record to a new game).
        mov r8, #0
        mov r9, #136
        mov r10, #200
        mov r11, #8
        clr r12
        call box
        mov r0, SC_SEL
        call sc_record
        mov r4, #2
        mov r5, #136
        movw rr10, @rr2
        call sc_entry
        br z, .out
        movw rr0, 2(rr8)        ; HS_G_DATE
        call sc_draw_date
        mov r0, HS_G_WAS(rr8)
        cmp r0, #0
        br z, .out
        add r4, #12
        movw rr12, #str_sc_was
        call draw_string
        movw rr12, rr8
        addw rr12, #HS_G_WAS
        mov r1, #9
.w:     mov r0, (rr12)+
        cmp r0, #0
        br z, .out
        call draw_char
        add r4, #6
        dbnz r1, .w
.out:   cmpw rr2, #RECORDS + (RECORD_COUNT - 1) * RECORD_SIZE
        br nz, .done
        add r4, #6
        movw rr12, #str_sc_next
        call draw_string
.done:  ret

; Mines' page: its top 5, each place with initials, time in seconds and date.
sc_draw_mines:
        mov r6, #INK
        mov r7, #PAPER
        movw rr2, #HS_MINES
        mov r1, #'1'
        mov r5, #32
.e:     mov r4, #20
        mov r0, r1
        call draw_char
        add r4, #12
        mov r0, @rr2
        cmp r0, #0
        br nz, .full
        movw rr12, #str_sc_empty
        call draw_string
        br .next
.full:  call draw_char          ; the initials
        add r4, #6
        mov r0, 1(rr2)
        call draw_char
        add r4, #6
        mov r0, 2(rr2)
        call draw_char
        add r4, #24
        mov r0, 3(rr2)          ; the time: three digits and "s"
        add r0, #'0'
        call draw_char
        add r4, #6
        mov r0, 4(rr2)
        call draw_dec2
        mov r0, #'s'
        call draw_char
        add r4, #24
        push r1
        movw rr0, 5(rr2)
        call sc_draw_date
        pop r1
.next:  addw rr2, #HS_MINES_SIZE
        add r5, #16
        inc r1
        cmp r1, #'1' + HS_MINES_COUNT
        br nz, .e
        ret

; The date word rr0 (defs.s, HS) as "10 Dec 26" at r4, r5; r4 moves past it. Nothing for 0000.
sc_draw_date:
        cmpw rr0, #0
        br z, .done
        pushw rr0
        pushw rr2
        pushw rr12
        mov r2, r0              ; year: bits 9-15
        srl r2
        mov r3, r1              ; month: bit 8 and bits 5-7
        srl r3
        swap r3
        and r3, #7
        bbc r0, #0, .m
        or r3, #8
.m:     and r1, #$1F            ; day
        mov r0, r1
        call draw_dec2
        add r4, #6
        cmp r3, #13             ; the month's name, 3 letters
        br c, .mon
        clr r3
.mon:   clr r12
        mov r13, r3
        mult rr12, #3
        addw rr12, #str_sc_months
        mov r1, #3
.c:     mov r0, (rr12)+
        call draw_char
        add r4, #6
        dbnz r1, .c
        add r4, #6
        mov r0, r2              ; the year counts from 1980 (as Settings shows it)
        add r0, #80
        cmp r0, #100
        br c, .y
        sub r0, #100
.y:     call draw_dec2
        popw rr12
        popw rr2
        popw rr0
.done:  ret

str_sc_carts:   .db "HIGH SCORES: CARTS", 0
str_sc_mines:   .db "HIGH SCORES: MINES", 0
str_sc_help:    .db "L/R PAGE  A ONLINE  B BACK", 0
str_sc_none:    .db "No scores yet", 0
str_sc_new:     .db "NEW", 0
str_sc_was:     .db "was ", 0
str_sc_next:    .db "NEXT OUT", 0
str_sc_empty:   .db "---", 0
str_sc_months:  .db "???JanFebMarAprMayJunJulAugSepOctNovDec"
