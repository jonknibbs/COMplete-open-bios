; The apps (docs/plan.md section 6, item 7; docs/apps.md): the open BIOS's own programs. Each
; lives in a kernel bank of its own and runs at MMU3 (6000-7FFF), with the shell's bank 3 still
; at MMU4, so it draws and reads events with the helpers in menu.s. An app ends by jumping back
; to `apps`. Up/Down pick, A or a touch on a row opens, B goes back to the menu.

; Each app: its name (word), its entry (word), its bank, a spare byte.
app_table:
        .dw str_app_scores, scores
        .db SCORES_BANK, 0
        .dw str_app_mines, mines
        .db MINES_BANK, 0
        .dw str_app_term, term
        .db TERM_BANK, 0
        .dw str_app_clock, clock
        .db CLOCK_BANK, 0
        .dw str_app_calc, calc
        .db CALC_BANK, 0
        .dw str_app_board, board
        .db BOARD_BANK, 0
APP_COUNT = 6

; Back from an app: the app's own RAM overlapped the music's (stopped at .open), so clear it first.
apps_back:
        clr r0                  ; no app runs now (ACTIVE_APP 1 while one did: power_off leaves the
        mov ACTIVE_APP, r0      ;   music's RAM alone then, as the app's data is in it)
        call mus_reset
apps:   call stop_refresh
        clr r0
        mov SH_ITEM, r0
.draw:  movw rr12, #str_apps
        call screen
        call draw_apps
        movw rr12, #str_apps_help
        call help
        call mus_start          ; the music, on the apps list (not inside an app)
.loop:  clr r0                  ; no auto-repeat: a held A or B mustn't act twice
        call next_event_with
        cmp r0, #$8C            ; B: back
        jmp z, menu
        cmp r0, #$8B            ; A: open
        br z, .open
        cmp r0, #EV_POWER
        br z, .power
        cmp r0, #$83
        br z, .up
        cmp r0, #$84
        br z, .down
        br nc, .loop
        dec r0                  ; a touch: its row picks the app (row 1 is the first)
        mov r1, r0
        clr r0
        mov r3, #13
        div rr0, rr2            ; r1 = row
        cmp r1, #0
        br z, .loop
        dec r1
        cmp r1, #APP_COUNT
        br nc, .loop
        mov SH_ITEM, r1
        br .open
.up:    mov r0, SH_ITEM
        cmp r0, #0
        br z, .loop
        dec r0
        br .item
.down:  mov r0, SH_ITEM
        cmp r0, #APP_COUNT - 1
        br z, .loop
        inc r0
.item:  mov SH_ITEM, r0          ; a move redraws only the markers: no flash
        mov r2, r0
        mov r1, #APP_COUNT
        mov r5, #24
        mov r8, #16
        call draw_markers_at
        br .loop
.power: call svc_power_off
        jmp menu
.open:  call mus_stop           ; an app has the sound to itself
        mov r0, #1              ; an app runs: MUS (0208-0227) is its RAM now, so power_off
        mov ACTIVE_APP, r0      ;   mustn't stop the music from it (apps_back clears this)
        clr r2
        mov r3, SH_ITEM
        mult rr2, #6
        addw rr2, #app_table
        mov r0, 4(rr2)
        mov MMU3, r0
        movw rr4, 2(rr2)
        jmp rr4

; One row per app, from y 24 in steps of 16 (touch rows 1 on).
draw_apps:
        mov r5, #24
        clr r1
        movw rr2, #app_table
.row:   mov r4, #4
        mov r0, #' '
        mov r6, SH_ITEM
        cmp r6, r1
        br nz, .m
        mov r0, #'>'
.m:     mov r6, #INK
        call draw_char
        add r4, #8
        movw rr12, @rr2
        call draw_string
        addw rr2, #6
        add r5, #16
        inc r1
        cmp r1, #APP_COUNT
        br nz, .row
        ret

str_apps:       .db "APPS", 0
str_apps_help:  .db "A OPEN  B BACK", 0
str_app_mines:  .db "Mines", 0
str_app_scores: .db "High scores", 0
str_app_term:   .db "Terminal", 0
str_app_clock:  .db "Clock", 0
str_app_calc:   .db "Calculator", 0
str_app_board:  .db "Board", 0

; Set up the score table in battery RAM (defs.s, HS; docs/apps.md, Battery RAM) if it isn't yet:
; all empty, initials AAA, and the best time an older open BIOS kept for Mines (FFF8-FFFA)
; as Mines' first entry, with initials --- and no date. Called by the shell at power-on.
OLD_MINES_SIG = $FFF8
hs_init:
        movw rr0, HS_SIG
        cmpw rr0, #HS_MAGIC
        br z, .done
        movw rr2, #HS + 2
        clr r0
.clr:   mov (rr2)+, r0
        cmpw rr2, #HS_END
        br nz, .clr
        mov r0, #'A'
        mov HS_INITIALS, r0
        mov HS_INITIALS + 1, r0
        mov HS_INITIALS + 2, r0
        mov r0, OLD_MINES_SIG
        cmp r0, #'M'
        br nz, .sig
        mov r0, #'-'
        mov HS_MINES, r0
        mov HS_MINES + 1, r0
        mov HS_MINES + 2, r0
        mov r0, OLD_MINES_SIG + 1
        mov HS_MINES + 3, r0
        mov r0, OLD_MINES_SIG + 2
        mov HS_MINES + 4, r0
        clr r0
        mov OLD_MINES_SIG, r0
.sig:   movw rr0, #HS_MAGIC
        movw HS_SIG, rr0
.done:  ret
