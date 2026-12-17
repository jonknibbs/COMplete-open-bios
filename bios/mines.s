; Mines: an app of the open BIOS (docs/apps.md). Open every cell of a 13 x 9 field that hides
; 18 mines; a number tells how many mines touch its cell. Our own design and art. Kernel bank
; MINES_BANK at MMU3 (6000-7FFF), with the shell's bank 3 at MMU4 (menu.s helpers).
;
; One field cell per touch cell: column c is touch column c, row r is touch row r + 1, so a
; touch lands on the cell drawn under it. Each cell is 15 x 16 pixels (14 x 15 drawn) from
; x 2, y 16; the bar at the top holds the mines left, a message and the time.

MN_COLS = 13
MN_ROWS = 9
MN_CELLS = MN_COLS * MN_ROWS    ; 117
MN_MINES = 18
MN_SAFE = MN_CELLS - MN_MINES

MN_FIELD = $0230                ; a byte a cell, in cart RAM (free while no cart runs; after MUS):
MN_COUNT = $0F                  ;   bits 0-3 the mines next to it
MN_MINE = 4                     ;   bit 4 a mine
MN_OPEN = 5                     ;   bit 5 opened
MN_FLAG = 6                     ;   bit 6 flagged
        .if MN_FIELD < MUS_END
        .error "MN_FIELD runs into the menu music's RAM (MUS, defs.s), which plays on in the apps"
        .endif

MN = $0310                      ; state, after the shell's SH bytes
MN_CUR = MN + 0                 ; the cursor's cell
MN_STATE = MN + 1               ; 0 no mines laid yet, 1 playing, 2 won, 3 lost
MN_FLAGS = MN + 2               ; flags placed
MN_LEFT = MN + 3                ; safe cells still closed
MN_SECH = MN + 4                ; time in seconds: hundreds (0-9)
MN_SECL = MN + 5                ;   and the rest (0-99)
MN_LASTS = MN + 6               ; the clock's seconds when last looked at
MN_BOOM = MN + 7                ; the mine that went off (FF none)
MN_SEED = MN + 8                ; random state (word)
MN_MORE = MN + 10               ; a flood pass opened something
MN_NEAR = MN + 11               ; flags counted round a number
MN_NEWBEST = MN + 12            ; the win's place in the top 5 (1-5), or 0
MN_REPEAT = MN + 13             ; input flags for the next event: 10 after a D-pad move, else 00
MN_INI = MN + 14                ; the initials being entered (3 letters)
MN_IPOS = MN + 17               ; the letter the cursor is on (0-2)

MN_NAMING = 4                   ; MN_STATE while a top-5 time waits for its initials

mines:  call hs_init
mn_new: call stop_refresh
        movw rr2, #MN_FIELD
        mov r1, #MN_CELLS
        clr r0
.clr:   mov (rr2)+, r0
        dbnz r1, .clr
        mov MN_STATE, r0
        mov MN_FLAGS, r0
        mov MN_SECH, r0
        mov MN_SECL, r0
        mov MN_NEWBEST, r0
        mov r0, #MN_SAFE
        mov MN_LEFT, r0
        mov r0, #4 * MN_COLS + 6  ; the middle
        mov MN_CUR, r0
        mov r0, #$FF
        mov MN_BOOM, r0
        clr r0                  ; 00: a button held from the screen before doesn't repeat
        mov MN_REPEAT, r0
        mov r0, CLOCK + 5
        mov MN_LASTS, r0
        call mn_draw_all
.go:    movw rr0, #5            ; look at the clock four times a second
        call refresh
.loop:  mov r0, MN_REPEAT       ; only the D-pad auto-repeats: a held A, B or touch acts once
        call next_event_with
        call is_refresh
        br nz, .key
        call mn_tick
        br .go
.key:   clr r1
        cmp r0, #$83
        br c, .rep
        cmp r0, #$87
        br nc, .rep
        mov r1, #$10
.rep:   push r0
        mov r0, r1
        mov MN_REPEAT, r0
        pop r0
        cmp r0, #$87            ; Menu: back to the apps
        jmp z, .quit
        cmp r0, #EV_POWER
        jmp z, .power
        mov r1, MN_STATE        ; entering initials: only that until A
        cmp r1, #MN_NAMING
        jmp z, .name
        cmp r0, #$8D            ; C: a new game
        jmp z, mn_new
        cmp r0, #$8B            ; A: dig
        jmp z, .dig
        cmp r0, #$8C            ; B: flag
        jmp z, .flag
        cmp r0, #$83
        jmp z, .up
        cmp r0, #$84
        jmp z, .down
        cmp r0, #$85
        jmp z, .left
        cmp r0, #$86
        jmp z, .right
        br nc, .loop
        cmp r0, #0              ; no event
        jmp z, .loop
        dec r0                  ; a touch: select the cell, or dig it if it was selected
        mov r1, r0
        clr r0
        mov r3, #MN_COLS
        div rr0, rr2            ; r1 = touch row, r2 = column
        cmp r1, #0
        jmp z, .loop            ; the bar
        dec r1
        mov r3, r1
        call mn_index
        mov r1, MN_CUR
        cmp r0, r1
        br z, .dig
        call mn_move
        jmp .loop
.dig:   call mn_dig
        call mn_check
        jmp .loop
.flag:  call mn_flag
        jmp .loop
.up:    call .xy
        cmp r3, #0
        jmp z, .loop
        dec r3
        br .move
.down:  call .xy
        cmp r3, #MN_ROWS - 1
        jmp z, .loop
        inc r3
        br .move
.left:  call .xy
        cmp r2, #0
        jmp z, .loop
        dec r2
        br .move
.right: call .xy
        cmp r2, #MN_COLS - 1
        jmp z, .loop
        inc r2
.move:  call mn_index
        call mn_move
        jmp .loop
.xy:    mov r0, MN_CUR
        jmp mn_xy
.name:  call mn_name_key
        jmp .loop
.power: call mn_unnamed
        call stop_refresh
        call svc_power_off
.quit:  call mn_unnamed
        call stop_refresh
        jmp apps_back
; Leaving while initials are asked for keeps the time with the initials as they stand.
mn_unnamed:
        mov r0, MN_STATE
        cmp r0, #MN_NAMING
        br nz, .done
        jmp mn_keep
.done:  ret

; ---------------------------------------------------------------- the field
; r2 = column, r3 = row of cell r0. Keeps r0 and r1.
mn_xy:  push r0
        push r1
        mov r1, r0
        clr r0
        mov r3, #MN_COLS
        div rr0, rr2            ; r1 = row, r2 = column
        mov r3, r1
        pop r1
        pop r0
        ret

; r0 = the cell at column r2, row r3.
mn_index:
        push r1
        clr r0
        mov r1, r3
        mult rr0, #MN_COLS
        add r1, r2
        mov r0, r1
        pop r1
        ret

; r1 = cell r0's byte.
mn_get: pushw rr14
        clr r14
        mov r15, r0
        mov r1, MN_FIELD(rr14)
        popw rr14
        ret

; Cell r0's byte = r1.
mn_put: pushw rr14
        clr r14
        mov r15, r0
        mov MN_FIELD(rr14), r1
        popw rr14
        ret

; Call rr12 with r0 = each neighbour of cell r0 in turn. Keeps r0, r2-r5, r8, r9 and rr12;
; the routine may change r0, r1, r6, r7, r10, r11, r14 and r15.
mn_each:
        push r0
        pushw rr2
        pushw rr4
        pushw rr8
        call mn_xy
        mov r8, r2              ; the middle
        mov r9, r3
        dec r3
        mov r5, #3
.row:   mov r2, r8
        dec r2
        mov r4, #3
.col:   cmp r2, #MN_COLS        ; off the field (-1 is FF)
        br nc, .skip
        cmp r3, #MN_ROWS
        br nc, .skip
        cmp r2, r8
        br nz, .call
        cmp r3, r9
        br z, .skip
.call:  call mn_index
        pushw rr2
        pushw rr4
        pushw rr8
        pushw rr12
        call rr12
        popw rr12
        popw rr8
        popw rr4
        popw rr2
.skip:  inc r2
        dbnz r4, .col
        inc r3
        dbnz r5, .row
        popw rr8
        popw rr4
        popw rr2
        pop r0
        ret

; Lay the mines at the first dig, none on the cursor's cell or next to it, so the first dig
; always opens an area; then the counts.
mn_place:
        movw rr0, MN_SEED       ; the time of the first dig stirs the seed
        mov r2, TICKS
        mov r3, CLOCK + 5
        xor r0, r2
        xor r1, r3
        movw MN_SEED, rr0
        mov r0, MN_CUR
        call mn_xy
        mov r8, r2
        mov r9, r3
        mov r5, #MN_MINES
.next:  movw rr0, MN_SEED
        call svc_random
        movw MN_SEED, rr0
        cmp r1, #MN_CELLS * 2   ; a cell from the low byte, evenly
        br nc, .next
        mov r0, r1
        cmp r0, #MN_CELLS
        br c, .cell
        sub r0, #MN_CELLS
.cell:  call mn_get
        bbs r1, #MN_MINE, .next
        call mn_xy
        sub r2, r8              ; within one of the cursor's column and row: try again
        add r2, #1
        cmp r2, #3
        br nc, .lay
        sub r3, r9
        add r3, #1
        cmp r3, #3
        br c, .next
.lay:   bset r1, #MN_MINE
        call mn_put
        movw rr12, #mn_count_nb
        call mn_each
        dbnz r5, .next
        mov r0, #1
        mov MN_STATE, r0
        ret

mn_count_nb:
        call mn_get
        inc r1
        jmp mn_put

; ---------------------------------------------------------------- moves
; Move the cursor to cell r0.
mn_move:
        mov r1, MN_CUR
        mov MN_CUR, r0
        push r0
        mov r0, r1
        call mn_draw_cell
        pop r0
        jmp mn_draw_cell

; A: open the cursor's cell; on an opened number with as many flags round it, open the rest
; of its neighbours.
mn_dig: mov r0, MN_STATE
        cmp r0, #2
        br nc, .done
        cmp r0, #0
        br nz, .play
        mov r0, MN_CUR          ; the first dig, on a flag: nothing (the mines wait)
        call mn_get
        bbs r1, #MN_FLAG, .done
        call mn_place
.play:  mov r0, MN_CUR
        call mn_get
        bbs r1, #MN_OPEN, .number
        jmp mn_open
.number:
        and r1, #MN_COUNT
        br z, .done
        push r1
        clr r1
        mov MN_NEAR, r1
        movw rr12, #mn_count_flag
        call mn_each
        pop r1
        mov r2, MN_NEAR
        cmp r1, r2
        br nz, .done
        movw rr12, #mn_open
        call mn_each
.done:  ret

mn_count_flag:
        call mn_get
        bbc r1, #MN_FLAG, .no
        mov r1, MN_NEAR
        inc r1
        mov MN_NEAR, r1
.no:    ret

; Open cell r0, if it is closed and not flagged: a mine ends the game, a 0 opens the cells
; round it. Keeps r0.
mn_open:
        mov r1, MN_STATE
        cmp r1, #2
        br nc, .done
        call mn_get
        bbs r1, #MN_OPEN, .done
        bbs r1, #MN_FLAG, .done
        bset r1, #MN_OPEN
        call mn_put
        bbs r1, #MN_MINE, .boom
        mov r1, MN_LEFT
        dec r1
        mov MN_LEFT, r1
        call mn_draw_cell
        call mn_get
        and r1, #MN_COUNT
        br nz, .done
        jmp mn_flood
.boom:  mov MN_BOOM, r0
        jmp mn_lose
.done:  ret

; Open the neighbours of every opened 0 until no more open. Keeps r0.
mn_flood:
        push r0
.pass:  clr r0
        mov MN_MORE, r0
.cell:  call mn_get
        bbc r1, #MN_OPEN, .next
        bbs r1, #MN_MINE, .next
        and r1, #MN_COUNT
        br nz, .next
        movw rr12, #mn_flood_nb
        call mn_each
.next:  inc r0
        cmp r0, #MN_CELLS
        br nz, .cell
        mov r0, MN_MORE
        cmp r0, #0
        br nz, .pass
        pop r0
        ret

mn_flood_nb:
        call mn_get
        bbs r1, #MN_OPEN, .no
        bbs r1, #MN_FLAG, .no
        bset r1, #MN_OPEN
        call mn_put
        mov r1, MN_LEFT
        dec r1
        mov MN_LEFT, r1
        mov r1, #1
        mov MN_MORE, r1
        call mn_draw_cell
.no:    ret

; B: flag the cursor's cell, or take its flag away.
mn_flag:
        mov r0, MN_STATE
        cmp r0, #2
        br nc, .done
        mov r0, MN_CUR
        call mn_get
        bbs r1, #MN_OPEN, .done
        mov r2, MN_FLAGS
        bbs r1, #MN_FLAG, .off
        bset r1, #MN_FLAG
        inc r2
        br .set
.off:   bclr r1, #MN_FLAG
        dec r2
.set:   mov MN_FLAGS, r2
        call mn_put
        call mn_draw_cell
        jmp mn_draw_bar
.done:  ret

; Lost: show every mine, and the flags that were wrong. Keeps r0.
mn_lose:
        mov r1, #3
        mov MN_STATE, r1
        push r0
        clr r0
.cell:  call mn_get
        bbc r1, #MN_MINE, .flag
        bbs r1, #MN_FLAG, .next
        bset r1, #MN_OPEN
        call mn_put
        br .draw
.flag:  bbc r1, #MN_FLAG, .next
.draw:  call mn_draw_cell
.next:  inc r0
        cmp r0, #MN_CELLS
        br nz, .cell
        pop r0
        ret

; After a dig: won when every safe cell is open (the mines get flags, the time may be the
; best); the bar shows how it stands.
mn_check:
        mov r0, MN_STATE
        cmp r0, #1
        br nz, .bar
        mov r0, MN_LEFT
        cmp r0, #0
        br nz, .bar
        mov r0, #2
        mov MN_STATE, r0
        clr r0
.cell:  call mn_get
        bbc r1, #MN_MINE, .next
        bbs r1, #MN_FLAG, .next
        bset r1, #MN_FLAG
        call mn_put
        call mn_draw_cell
.next:  inc r0
        cmp r0, #MN_CELLS
        br nz, .cell
        mov r0, #MN_MINES
        mov MN_FLAGS, r0
        call mn_rank
.bar:   jmp mn_draw_bar

; A win: if its time beats one of the top 5 (HS_MINES, best first; an empty entry is beaten
; by any time, an equal time is not), ask for initials (MN_NAMING), starting from the last
; ones entered.
mn_rank:
        movw rr4, #HS_MINES
        clr r2                  ; the place
.entry: mov r0, @rr4
        cmp r0, #0
        br z, .found
        mov r0, MN_SECH
        mov r1, 3(rr4)
        cmp r0, r1
        br c, .found
        br nz, .next
        mov r0, MN_SECL
        mov r1, 4(rr4)
        cmp r0, r1
        br c, .found
.next:  addw rr4, #HS_MINES_SIZE
        inc r2
        cmp r2, #HS_MINES_COUNT
        br nz, .entry
        ret
.found: inc r2
        mov MN_NEWBEST, r2
        mov r0, HS_INITIALS
        mov MN_INI, r0
        mov r0, HS_INITIALS + 1
        mov MN_INI + 1, r0
        mov r0, HS_INITIALS + 2
        mov MN_INI + 2, r0
        clr r0
        mov MN_IPOS, r0
        mov r0, #MN_NAMING
        mov MN_STATE, r0
        ret

; A key while entering initials (r0): Up/Down change the letter (A-Z, round), Left/Right
; move, A keeps the time.
mn_name_key:
        mov r2, MN_IPOS
        clr r14
        mov r15, r2
        mov r1, MN_INI(rr14)
        cmp r0, #$8B
        br z, mn_keep
        cmp r0, #$83
        br z, .next
        cmp r0, #$84
        br z, .prev
        cmp r0, #$85
        br z, .left
        cmp r0, #$86
        br z, .right
        ret
.next:  inc r1
        cmp r1, #'Z' + 1
        br nz, .set
        mov r1, #'A'
        br .set
.prev:  dec r1
        cmp r1, #'A'
        br nc, .set
        mov r1, #'Z'
.set:   mov MN_INI(rr14), r1
        jmp mn_draw_bar
.left:  cmp r2, #0
        br z, .done
        dec r2
        br .pos
.right: cmp r2, #2
        br z, .done
        inc r2
.pos:   mov MN_IPOS, r2
        jmp mn_draw_bar
.done:  ret

; Put the win into the top 5 at place MN_NEWBEST (1-5): the entries from there move down one
; (the fifth drops off), then the initials, the time and today's date. The initials become the
; next default.
mn_keep:
        mov r3, MN_NEWBEST
        dec r3
        clr r2
        mult rr2, #HS_MINES_SIZE        ; rr2 = the place's offset
        mov r1, #(HS_MINES_COUNT - 1) * HS_MINES_SIZE
        sub r1, r3              ; bytes to move: the entries from the place to the fourth
        br z, .put
        movw rr4, #HS_MINES + (HS_MINES_COUNT - 1) * HS_MINES_SIZE - 1
.move:  mov r0, @rr4            ; from the end, so nothing is overwritten before it moves
        mov HS_MINES_SIZE(rr4), r0
        subw rr4, #1
        dbnz r1, .move
.put:   movw rr4, #HS_MINES
        addw rr4, rr2
        mov r0, MN_INI
        mov @rr4, r0
        mov HS_INITIALS, r0
        mov r0, MN_INI + 1
        mov 1(rr4), r0
        mov HS_INITIALS + 1, r0
        mov r0, MN_INI + 2
        mov 2(rr4), r0
        mov HS_INITIALS + 2, r0
        mov r0, MN_SECH
        mov 3(rr4), r0
        mov r0, MN_SECL
        mov 4(rr4), r0
        call hs_date
        mov 5(rr4), r0
        mov 6(rr4), r1
        mov r0, #2              ; won
        mov MN_STATE, r0
        jmp mn_draw_bar

; A second more while playing, when the clock's seconds change (up to 999).
mn_tick:
        mov r0, CLOCK + 5
        mov r1, MN_LASTS
        cmp r0, r1
        br z, .done
        mov MN_LASTS, r0
        mov r0, MN_STATE
        cmp r0, #1
        br nz, .done
        mov r0, MN_SECL
        mov r1, MN_SECH
        inc r0
        cmp r0, #100
        br c, .set
        clr r0
        inc r1
        cmp r1, #10
        br c, .set
        mov r0, #99
        mov r1, #9
.set:   mov MN_SECL, r0
        mov MN_SECH, r1
        jmp mn_draw_time
.done:  ret

; ---------------------------------------------------------------- drawing
mn_draw_all:
        call svc_gfx_init
        mov r9, #0
        mov r11, #16
        call bar
        call mn_draw_bar
        clr r0
.cell:  call mn_draw_cell
        inc r0
        cmp r0, #MN_CELLS
        br nz, .cell
        ret

; The bar: a flag and the mines not yet flagged, the message, the time.
mn_draw_bar:
        mov r6, #PAPER
        mov r7, #INK
        mov r4, #4
        mov r5, #4
        movw rr2, #mn_flag_glyph
        call draw_glyph
        add r4, #8
        mov r0, #MN_MINES
        mov r1, MN_FLAGS
        sub r0, r1
        br nc, .count
        clr r0
.count: call draw_dec2
        mov r4, #34
        movw rr12, #str_mn_play
        mov r0, MN_STATE
        cmp r0, #2
        br c, .msg
        cmp r0, #MN_NAMING
        br z, .name
        movw rr12, #str_mn_lost
        cmp r0, #3
        br z, .msg
        movw rr12, #str_mn_won
        mov r0, MN_NEWBEST
        cmp r0, #0
        br z, .msg
        movw rr12, #str_mn_top5
        cmp r0, #1
        br nz, .msg
        movw rr12, #str_mn_best
.msg:   call draw_string
        br mn_draw_time
.name:  movw rr12, #str_mn_name ; the three letters over its gap, the cursor's inverted
        call draw_string
        mov r4, #34 + 11 * 6
        clr r1
.letter:
        clr r14
        mov r15, r1
        mov r0, MN_INI(rr14)
        mov r6, #PAPER
        mov r7, #INK
        mov r2, MN_IPOS
        cmp r2, r1
        br nz, .draw
        mov r6, #INK
        mov r7, #PAPER
.draw:  call draw_char
        add r4, #6
        inc r1
        cmp r1, #3
        br nz, .letter
mn_draw_time:
        mov r6, #PAPER
        mov r7, #INK
        mov r4, #180
        mov r5, #4
        mov r0, MN_SECH
        add r0, #'0'
        call draw_char
        add r4, #6
        mov r0, MN_SECL
        call draw_dec2
        mov r6, #INK
        mov r7, #PAPER
        ret

; Draw cell r0: closed (raised, maybe flagged), open (blank or its number), or a mine; with
; the cursor's frame if it is there. Keeps every register.
mn_draw_cell:
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr6
        pushw rr8
        pushw rr10
        pushw rr12
        mov r13, r0
        call mn_xy
        clr r10                 ; r8 = x = 2 + 15 column, r9 = y = 16 + 16 row
        mov r11, r2
        mult rr10, #15
        add r11, #2
        mov r8, r11
        mov r9, r3
        swap r9
        add r9, #16
        call mn_get
        mov r10, #14
        mov r11, #15
        bbs r1, #MN_OPEN, .open
        mov r12, #2             ; closed: a light face with a dark edge at the right and bottom
        call box
        mov r10, #13
        mov r11, #14
        mov r12, #1
        call box
        mov r10, #14
        mov r11, #15
        bbc r1, #MN_FLAG, .cursor
        mov r6, #INK
        mov r7, #1
        movw rr2, #mn_flag_glyph
        mov r0, MN_STATE        ; lost, and no mine under the flag: a cross
        cmp r0, #3
        br nz, .glyph
        bbs r1, #MN_MINE, .glyph
        movw rr2, #mn_wrong_glyph
        br .glyph
.open:  mov r12, #PAPER
        mov r6, #INK
        mov r7, #PAPER
        bbc r1, #MN_MINE, .num
        mov r0, MN_BOOM         ; the mine that went off is drawn inverted
        cmp r0, r13
        br nz, .mine
        mov r12, #INK
        mov r6, #PAPER
        mov r7, #INK
.mine:  call box
        movw rr2, #mn_mine_glyph
        br .glyph
.num:   call box
        and r1, #MN_COUNT
        br z, .cursor
        mov r0, r1
        add r0, #'0'
        mov r4, r8
        add r4, #4
        mov r5, r9
        add r5, #4
        call draw_char
        br .cursor
.glyph: mov r4, r8
        add r4, #4
        mov r5, r9
        add r5, #4
        call draw_glyph
.cursor:
        mov r0, MN_CUR
        cmp r0, r13
        br nz, .done
        mov r12, #INK           ; a frame two pixels wide
        mov r10, #14
        mov r11, #2
        call box
        add r9, #13
        call box
        sub r9, #13
        mov r10, #2
        mov r11, #15
        call box
        add r8, #12
        call box
.done:  popw rr12
        popw rr10
        popw rr8
        popw rr6
        popw rr4
        popw rr2
        popw rr0
        ret

; Our glyphs, 8 rows of 6 columns (bit 7 at the left).
mn_flag_glyph:
        .db %00111000
        .db %00111100
        .db %00111000
        .db %00100000
        .db %00100000
        .db %00100000
        .db %01110000
        .db %00000000
mn_mine_glyph:
        .db %00100000
        .db %10101000
        .db %01110000
        .db %11111000
        .db %01110000
        .db %10101000
        .db %00100000
        .db %00000000
mn_wrong_glyph:
        .db %00000000
        .db %10001000
        .db %01010000
        .db %00100000
        .db %01010000
        .db %10001000
        .db %00000000
        .db %00000000

; Each 22 characters, so one covers another.
str_mn_play:    .db "A DIG B FLAG MENU QUIT", 0
str_mn_won:     .db "CLEARED!  C NEW GAME  ", 0
str_mn_best:    .db "NEW BEST! C NEW GAME  ", 0
str_mn_top5:    .db "TOP 5!    C NEW GAME  ", 0
str_mn_name:    .db "TOP 5 NAME     A OK   ", 0
str_mn_lost:    .db "BANG! C NEW GAME      ", 0
