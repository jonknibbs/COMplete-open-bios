; The shell's screens (phase 7, docs/plan.md section 6): the menu with both slots, the save
; manager, settings and a test screen. Our own design and font (assets/font8.txt); plain
; shapes in the four shades. Runs from kernel bank 3 at MMU4 (8000-9FFF), which the BIOS keeps
; mapped while no cart runs.

SH = $0300                      ; the shell's RAM while it runs (no cart is running then)
SH_SEL = SH + 0                 ; selected slot (0, 1) or list row
SH_TIMER = SH + 1               ; the software timer the screen refreshes on
SH_CONFIRM = SH + 2             ; 1: the next A deletes
SH_ITEM = SH + 3                ; settings or apps row
SH_VIEW = SH + 4                ; test screen: 0 input, else battery RAM page + 1
SH_TMP = SH + 8                 ; 8 bytes of number text

SETTINGS = $FFF0                ; battery RAM: "OB", start mode, auto-off mode
SET_START = SETTINGS + 2        ; 0 the menu, 1 the cart in slot 1
SET_OFF = SETTINGS + 3          ; 0 3 minutes, 1 5 minutes, 2 never
SET_CLICK = SETTINGS + 4        ; 1: the menu clicks on each key and touch

INK = 3
PAPER = 0

; ---------------------------------------------------------------- text
; Draw character r0 at pixel column r4, row r5 (a multiple of 4), ink r6, paper r7, on page 0:
; 6 columns of the 8 x 8 glyph. Keeps every register.
draw_char:
        pushw rr2
        push r0
        sub r0, #$20
        cmp r0, #95
        br c, .in
        clr r0
.in:    clr r2                  ; rr2: the glyph's rows
        mov r3, r0
        mult rr2, #8
        addw rr2, #font8
        pop r0
        call draw_glyph
        popw rr2
        ret

; Draw the 8 x 8 glyph at rr2 (a byte a row, bit 7 at the left; 6 columns drawn) at pixel
; column r4, row r5 (a multiple of 4), ink r6, paper r7, on page 0. Keeps every register.
draw_glyph:
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr8
        pushw rr10
        pushw rr12
        clr r8                  ; rr8: its VRAM byte
        mov r9, r4
        mult rr8, #40
        addw rr8, #$A000
        mov r11, r5
        srl r11
        srl r11
        clr r10
        addw rr8, rr10
        mov r12, #$80           ; the column's bit
        mov r13, #6
.col:   movw rr10, rr2
        call .half
        mov @rr8, r0
        call .half
        mov 1(rr8), r0
        srl r12
        addw rr8, #40
        dec r13
        br nz, .col
        popw rr12
        popw rr10
        popw rr8
        popw rr4
        popw rr2
        popw rr0
        ret
; r0 = four pixels of the column, from the rows at rr10 on.
.half:  clr r0
        mov r1, #4
.px:    sll r0
        sll r0
        mov r4, (rr10)+
        and r4, r12
        mov r5, r7
        br z, .pen
        mov r5, r6
.pen:   or r0, r5
        dbnz r1, .px
        ret

; Draw the zero-terminated string at rr12 from column r4, row r5; r4 moves past it.
draw_string:
        push r0
.next:  mov r0, (rr12)+
        cmp r0, #0
        br z, .done
        call draw_char
        add r4, #6
        br .next
.done:  pop r0
        ret

; Two decimal digits of r0 (0-99), then r4 moves on.
draw_dec2:
        pushw rr0
        mov r1, #'0'
.tens:  cmp r0, #10
        br c, .ones
        sub r0, #10
        inc r1
        br .tens
.ones:  push r0
        mov r0, r1
        call draw_char
        add r4, #6
        pop r0
        add r0, #'0'
        call draw_char
        add r4, #6
        popw rr0
        ret

; Two hex digits of r0, then r4 moves on.
draw_hex2:
        push r0
        push r0
        swap r0
        call .digit
        pop r0
        call .digit
        pop r0
        ret
.digit: and r0, #$0F
        add r0, #'0'
        cmp r0, #'9' + 1
        br c, .d
        add r0, #'A' - '9' - 1
.d:     call draw_char
        add r4, #6
        ret

; Fill column r8, row r9, r10 x r11 with colour r12 on page 0.
box:    push r13
        clr r13
        call fill_rect
        pop r13
        ret

; A bar across the screen at row r9, r11 high, in the ink colour.
bar:    pushw rr8
        pushw rr10
        push r12
        clr r8
        mov r10, #200
        mov r12, #INK
        call box
        pop r12
        popw rr10
        popw rr8
        ret

; A fresh screen: LCD set up, both pages cleared, the title bar with the string at rr12.
screen: call svc_gfx_init
        mov r9, #0
        mov r11, #16
        call bar
        mov r4, #4
        mov r5, #4
        mov r6, #PAPER
        mov r7, #INK
        call draw_string
        mov r6, #INK
        mov r7, #PAPER
        ret

; The help line at the bottom, from rr12.
help:   mov r9, #144
        mov r11, #16
        call bar
        mov r4, #4
        mov r5, #148
        mov r6, #PAPER
        mov r7, #INK
        call draw_string
        mov r6, #INK
        mov r7, #PAPER
        ret

; ---------------------------------------------------------------- events
; Wait for the next event: r0 = code. Buttons and touch, with auto-repeat.
next_event:
        mov r0, #$10
; The same with the input flags r0 (spec 1.6, 00BD): 00 for no auto-repeat.
next_event_with:
        push r1
        mov INPUT_FLAGS, r0
        call svc_get_event
        cmp r0, #$8F            ; a key or touch: click, if that's set
        br nc, .done
        push r0
        mov r0, SET_CLICK
        cmp r0, #1
        pop r0
        br nz, .done
        call svc_click
.done:  pop r1
        ret

; Start the screen's refresh timer for rr0 counts.
refresh:
        call svc_timer_start
        mov SH_TIMER, r0
        ret

; Is event r0 the refresh timer's? Z set if so.
is_refresh:
        push r1
        mov r1, SH_TIMER
        add r1, #EV_TIMER
        cmp r0, r1
        pop r1
        ret

; Stop the refresh timer.
stop_refresh:
        pushw rr0
        mov r1, SH_TIMER
        cmp r1, #7
        br uge, .none
        mov r0, #2
        call svc_timer_ctl
.none:  popw rr0
        ret

; ---------------------------------------------------------------- the menu
menu:   mov MMU4, #3
        mov SPH, #$03
        mov SPL, #$FF
        clr r0
        mov ACTIVE_APP, r0
        mov SH_SEL, r0
        call detect_carts
        mov r0, CART_PRESENT    ; start on a slot with a runnable cart
        bbs r0, #0, .draw
        bbc r0, #1, .draw
        mov r0, #1
        mov SH_SEL, r0
.draw:  call draw_menu
        movw rr0, #20
        call refresh
.loop:  call next_event
        call is_refresh
        br nz, .key
        call draw_clock
        movw rr0, #20
        call refresh
        br .loop
.key:   cmp r0, #$85            ; Left / Right: the other slot
        br z, .other
        cmp r0, #$86
        br z, .other
        cmp r0, #$8B            ; A: start
        br z, .start
        cmp r0, #$8C            ; B: saves
        jmp z, saves
        cmp r0, #$8D            ; C: settings
        jmp z, settings
        cmp r0, #$8E            ; D: test
        jmp z, test
        cmp r0, #$87            ; Menu: apps
        jmp z, apps
        cmp r0, #EV_POWER
        br z, .power
        cmp r0, #$83            ; a touch: a slot's half of the screen, or the help line
        br uge, .loop
        dec r0
        mov r1, r0              ; r1 = column, r0 = row
        clr r0
.row:   cmp r1, #13
        br c, .cell
        sub r1, #13
        inc r0
        br .row
.cell:  cmp r0, #9
        br z, .helpline
        clr r2
        cmp r1, #6
        br c, .pick
        br z, .loop
        mov r2, #1
.pick:  mov SH_SEL, r2
        br .start
.helpline:
        cmp r1, #2              ; GO, SAVES, SET, TEST, APPS under the help line
        br c, .start
        cmp r1, #5
        jmp c, saves
        cmp r1, #8
        jmp c, settings
        cmp r1, #10
        jmp c, test
        jmp apps
.other: mov r0, SH_SEL
        xor r0, #1
        mov SH_SEL, r0
        call draw_slots
        jmp .loop
.power: call stop_refresh
        call svc_power_off
.start: mov r0, SH_SEL          ; start the selected slot's cart, if it can run from there
        mov r1, CART_PRESENT
        cmp r0, #0
        br nz, .s2
        bbs r1, #0, .go1
        jmp .loop
.go1:   call stop_refresh
        jmp shell_slot1
.s2:    bbs r1, #1, .go2
        jmp .loop
.go2:   call stop_refresh
        jmp shell_slot2

draw_menu:
        movw rr12, #str_title
        call screen
        call draw_clock
        call draw_slots
        movw rr12, #str_menu_help
        jmp help

; The clock at the top right: HH:MM:SS.
draw_clock:
        mov r4, #148
        mov r5, #4
        mov r6, #PAPER
        mov r7, #INK
        mov r0, CLOCK + 3
        call draw_dec2
        mov r0, #':'
        call draw_char
        add r4, #6
        mov r0, CLOCK + 4
        call draw_dec2
        mov r0, #':'
        call draw_char
        add r4, #6
        mov r0, CLOCK + 5
        call draw_dec2
        mov r6, #INK
        mov r7, #PAPER
        ret

; Both slots: a frame (dark when selected), the icon, the title.
draw_slots:
        mov r6, #INK
        mov r7, #PAPER
        clr r2
        call draw_slot
        mov r2, #1
draw_slot:
        mov r8, #12             ; frame at x 12 or 108, y 24, 80 x 80
        cmp r2, #0
        br z, .x
        mov r8, #108
.x:     mov r9, #24
        mov r10, #80
        mov r11, #80
        mov r12, #1
        mov r0, SH_SEL
        cmp r0, r2
        br nz, .frame
        mov r12, #INK
.frame: call box
        add r8, #4
        add r9, #4
        mov r10, #72
        mov r11, #72
        clr r12
        call box
        mov r4, r8              ; the title below: r4 = x
        mov r5, #108
        clr r1                  ; r1 = the slot's header bank
        mov r0, SLOT1_BANK
        mov P3, #$7F
        cmp r2, #0
        br z, .bank
        mov r0, SLOT2_BANK
        mov P3, #$BF
.bank:  mov r1, r0
        cmp r1, #0
        br nz, .cart
        movw rr12, #str_empty
        call draw_string
        br .done
.cart:  mov MMU2, r1
        movw rr12, #$4011       ; the 9-byte title
        mov r3, #9
.t:     mov r0, (rr12)+
        call draw_char
        add r4, #6
        dbnz r3, .t
        mov r0, $400E           ; the icon: image bank, x, y (none, or compressed: no picture)
        cmp r0, #0
        br z, .noicon
        mov r0, $4004
        bbs r0, #3, .noicon
        mov r0, $400E
        mov DMBR, r0
        mov r0, $400F
        mov DMY1, r0
        mov r0, $4010
        mov DMX1, r0
        mov DMDY, #63
        mov DMDX, #63
        mov r0, r8
        add r0, #4
        mov DMY2, r0
        mov r0, r9
        add r0, #4
        mov DMX2, r0
        mov DMVP, #0
        mov DMPL, #$E4
        mov r0, #$83
        call dma_run
        br .done
.noicon:
        mov r4, r8
        add r4, #18
        mov r5, #60
        movw rr12, #str_cart
        call draw_string
.done:  mov P3, #$7F
        ret

; ---------------------------------------------------------------- the save manager
; The ten records, most recently used first. A deletes (press it twice), B goes back.
saves:  call stop_refresh
        clr r0
        mov SH_SEL, r0
        mov SH_CONFIRM, r0
.draw:  movw rr12, #str_saves
        call screen
        call draw_records
        movw rr12, #str_saves_help
        mov r0, SH_CONFIRM
        cmp r0, #0
        br z, .h
        movw rr12, #str_confirm
.h:     call help
.loop:  call next_event
        cmp r0, #$8C
        jmp z, menu
        cmp r0, #$83
        br z, .up
        cmp r0, #$84
        br z, .down
        cmp r0, #$8B
        br nz, .loop
        mov r0, SH_CONFIRM      ; A: ask, then delete
        cmp r0, #0
        br nz, .delete
        mov r0, #1
        mov SH_CONFIRM, r0
        br .draw
.delete:
        call delete_record
        br .cancel
.up:    mov r0, SH_SEL
        cmp r0, #0
        br z, .cancel
        dec r0
        br .sel
.down:  mov r0, SH_SEL
        cmp r0, #RECORD_COUNT - 1
        br z, .cancel
        inc r0
.sel:   mov SH_SEL, r0
.cancel:
        clr r0
        mov SH_CONFIRM, r0
        br .draw

; One line per record: marker, number, id, and the title of an inserted cart with that id.
; The last record, when all ten are used, is the one a new game would push out.
draw_records:
        movw rr2, #RECORDS
        clr r1                  ; record
        mov r5, #20
.rec:   mov r4, #4
        mov r0, #' '
        mov r6, SH_SEL
        cmp r6, r1
        br nz, .m
        mov r0, #'>'
.m:     mov r6, #INK
        call draw_char
        add r4, #6
        mov r0, r1
        inc r0
        call draw_dec2
        add r4, #6
        movw rr8, @rr2
        cmpw rr8, #0
        br nz, .used
        movw rr12, #str_free
        call draw_string
        br .nextrec
.used:  mov r0, r8
        call draw_hex2
        mov r0, r9
        call draw_hex2
        add r4, #6
        call title_for          ; the title of a cart with id rr8, if one is inserted
        cmp r1, #RECORD_COUNT - 1
        br nz, .nextrec
        movw rr12, #str_next
        mov r4, #170
        call draw_string
.nextrec:
        addw rr2, #RECORD_SIZE
        add r5, #12
        inc r1
        cmp r1, #RECORD_COUNT
        br nz, .rec
        ret

; Draw the title of the inserted cart whose program id is rr8, if there is one.
title_for:
        pushw rr0
        pushw rr2
        mov r0, SLOT1_BANK
        mov P3, #$7F
        call .try
        mov r0, SLOT2_BANK
        mov P3, #$BF
        call .try
        mov P3, #$7F
        popw rr2
        popw rr0
        ret
.try:   cmp r0, #0
        br z, .no
        mov MMU2, r0
        movw rr10, $401A
        cmpw rr10, rr8
        br nz, .no
        movw rr12, #$4011
        mov r3, #9
.t:     mov r0, (rr12)+
        call draw_char
        add r4, #6
        dbnz r3, .t
.no:    ret

; The cartridge-start screen, between the launch init and the start message: about 239
; frames (spec 2.4, 2.6), as 814 system ticks. The title of the cart whose header is mapped at
; MMU2, and a bar that fills.
start_screen:
        movw rr12, #str_title
        call screen
        movw rr12, #$4011       ; the title, 9 characters, centred
        mov r4, #73
        mov r5, #64
        mov r3, #9
.t:     mov r0, (rr12)+
        call draw_char
        add r4, #6
        dbnz r3, .t
        mov r8, #19             ; the bar's frame
        mov r9, #99
        mov r10, #162
        mov r11, #10
        mov r12, #1
        call box
        mov r8, #20
        mov r9, #100
        mov r10, #160
        mov r11, #8
        clr r12
        call box
        mov r12, #INK
        mov r10, #1             ; one pixel more every 5 ticks: 800 ticks
.grow:  mov r3, #5
        call wait_ticks
        call box
        inc r10
        cmp r10, #161
        br nz, .grow
        mov r3, #14
        jmp wait_ticks

; Wait r3 system ticks.
wait_ticks:
        push r0
        push r1
.tick:  mov r0, TICKS
.same:  mov r1, TICKS
        cmp r0, r1
        br z, .same
        dbnz r3, .tick
        pop r1
        pop r0
        ret

; Delete record SH_SEL: the ones after it move up and the last becomes free (id 0000, data FF).
; Copy 64 bytes from rr4 to rr6, keeping every register. The menu's own copy: save.s's
; copy_record is in bank 7, which is not mapped while the menu runs.
menu_copy:
        pushw rr4
        pushw rr6
        push r0
        push r1
        mov r1, #RECORD_SIZE
.copy:  mov r0, (rr4)+
        mov (rr6)+, r0
        dbnz r1, .copy
        pop r1
        pop r0
        popw rr6
        popw rr4
        ret

delete_record:
        mov r1, SH_SEL
        clr r2
        mov r3, r1
        mult rr2, #RECORD_SIZE
        addw rr2, #RECORDS      ; rr2 = the record
.move:  cmp r1, #RECORD_COUNT - 1
        br z, .last
        movw rr6, rr2
        movw rr4, rr2
        addw rr4, #RECORD_SIZE
        call menu_copy
        movw rr2, rr4
        inc r1
        br .move
.last:  clr r0
        mov (rr2)+, r0
        mov (rr2)+, r0
        mov r0, #$FF
        mov r1, #RECORD_SIZE - 2
.ff:    mov (rr2)+, r0
        dbnz r1, .ff
        ret

; ---------------------------------------------------------------- settings
; Up/Down choose a row, Left/Right change it, B saves and goes back.
settings:
        call stop_refresh
        call load_settings
        clr r0
        mov SH_ITEM, r0
.draw:  movw rr12, #str_settings
        call screen
        call draw_settings
        movw rr12, #str_set_help
        call help
.loop:  call next_event
        cmp r0, #$8C
        br z, .back
        cmp r0, #$83
        br z, .up
        cmp r0, #$84
        br z, .down
        cmp r0, #$85
        br z, .less
        cmp r0, #$86
        br z, .more
        br .loop
.back:  call apply_settings
        jmp menu
.up:    mov r0, SH_ITEM
        cmp r0, #0
        br z, .loop
        dec r0
        br .item
.down:  mov r0, SH_ITEM
        cmp r0, #7
        br z, .loop
        inc r0
.item:  mov SH_ITEM, r0
        br .draw
.less:  mov r2, #$FF
        br .change
.more:  mov r2, #1
.change:
        call change_setting
        br .draw

; Add r2 (1 or -1) to the setting in row SH_ITEM, wrapping within its range.
change_setting:
        mov r0, SH_ITEM
        clr r4
        mov r5, r0
        mult rr4, #4
        addw rr4, #setting_rows ; address (word), first, last
        movw rr6, @rr4
        mov r0, @rr6
        add r0, r2
        mov r1, 2(rr4)
        mov r3, 3(rr4)
        cmp r2, #1
        br nz, .down
        cmp r0, r3
        br ule, .set
        mov r0, r1
        br .set
.down:  cmp r0, r3              ; below the first wraps to the last (as unsigned: past it)
        br ugt, .wrap
        cmp r0, r1
        br uge, .set
.wrap:  mov r0, r3
.set:   mov @rr6, r0
        ret

; Each settings row: the byte it changes, its first and last value.
setting_rows:
        .dw SET_START
        .db 0, 1
        .dw SET_OFF
        .db 0, 2
        .dw CLOCK
        .db 0, 99
        .dw CLOCK + 1
        .db 1, 12
        .dw CLOCK + 2
        .db 1, 31
        .dw CLOCK + 3
        .db 0, 23
        .dw CLOCK + 4
        .db 0, 59
        .dw SET_CLICK
        .db 0, 1

draw_settings:
        mov r5, #24
        clr r1
.row:   mov r4, #4
        mov r0, #' '
        mov r2, SH_ITEM
        cmp r2, r1
        br nz, .m
        mov r0, #'>'
.m:     call draw_char
        add r4, #8
        clr r2                  ; the row's label
        mov r3, r1
        addw rr2, rr2
        addw rr2, #setting_labels
        movw rr12, @rr2
        call draw_string
        mov r4, #110
        cmp r1, #0
        br nz, .off
        movw rr12, #str_menu_word
        mov r0, SET_START
        cmp r0, #0
        br z, .str
        movw rr12, #str_slot1
        br .str
.off:   cmp r1, #7
        br nz, .notclick
        movw rr12, #str_off_word
        mov r0, SET_CLICK
        cmp r0, #1
        br nz, .str
        movw rr12, #str_on_word
        br .str
.notclick:
        cmp r1, #1
        br nz, .num
        movw rr12, #str_3min
        mov r0, SET_OFF
        cmp r0, #0
        br z, .str
        movw rr12, #str_5min
        cmp r0, #1
        br z, .str
        movw rr12, #str_never
.str:   call draw_string
        br .nextrow
.num:   clr r2                  ; a clock byte
        mov r3, r1
        sll r3
        sll r3
        addw rr2, #setting_rows
        movw rr2, @rr2
        mov r0, @rr2
        cmp r1, #2
        br nz, .dec
        add r0, #80             ; the year counts from 1980
        cmp r0, #100
        br c, .c19
        push r0
        movw rr12, #str_20
        call draw_string
        pop r0
        sub r0, #100
        br .dec
.c19:   push r0
        movw rr12, #str_19
        call draw_string
        pop r0
.dec:   call draw_dec2
.nextrow:
        add r5, #16
        inc r1
        cmp r1, #8
        jmp nz, .row
        ret

setting_labels:
        .dw str_l_start, str_l_off, str_l_year, str_l_month, str_l_day, str_l_hour, str_l_min
        .dw str_l_click

; Settings from battery RAM, or the defaults if they were never saved.
load_settings:
        movw rr0, SETTINGS
        cmpw rr0, #$4F42        ; "OB"
        br z, .ok
        movw rr0, #$4F42
        movw SETTINGS, rr0
        clr r0
        mov SET_START, r0
        mov SET_OFF, r0
        mov SET_CLICK, r0
.ok:    ret

; Put the auto-off setting into effect.
apply_settings:
        call load_settings
        bclr SYS_FLAGS2, #2
        bclr SYS_FLAGS, #5
        mov r0, SET_OFF
        cmp r0, #1
        br c, .reload
        br nz, .never
        bset SYS_FLAGS2, #2
.reload:
        jmp auto_off_reload
.never: bset SYS_FLAGS, #5
        ret

; ---------------------------------------------------------------- test screen
; Shows the buttons held and the touched cell, live; A shows battery RAM instead, Up/Down page
; through it; B goes back.
test:   call stop_refresh
        clr r0
        mov SH_VIEW, r0
.draw:  movw rr12, #str_test
        call screen
        movw rr12, #str_test_help
        call help
.update:
        call draw_test
        mov r0, SH_VIEW         ; only the input view changes by itself
        cmp r0, #0
        br nz, .loop
        movw rr0, #1
        call refresh
.loop:  call next_event
        call is_refresh
        br z, .update
        cmp r0, #$8C
        br z, .back
        mov r1, SH_VIEW
        cmp r0, #$8B
        br z, .toggle
        cmp r1, #0
        br z, .loop
        cmp r0, #$83
        br z, .up
        cmp r0, #$84
        br nz, .loop
        cmp r1, #32             ; 32 pages of 64 bytes: F800-FFFF
        br z, .loop
        inc r1
        br .view
.up:    cmp r1, #1
        br z, .loop
        dec r1
        br .view
.toggle:
        cmp r1, #0
        mov r1, #1
        br z, .view
        clr r1
.view:  mov SH_VIEW, r1
        call stop_refresh
        br .draw
.back:  call stop_refresh
        jmp menu

draw_test:
        mov r6, #INK
        mov r7, #PAPER
        mov r0, SH_VIEW
        cmp r0, #0
        jmp nz, draw_battery
        mov r4, #4              ; the buttons held, by name
        mov r5, #32
        movw rr12, #str_buttons
        call draw_string
        mov r8, #0              ; clear the names' line
        mov r9, #48
        mov r10, #200
        mov r11, #24
        clr r12
        call box
        movw rr0, #$7FFF
        call read3
        mov r4, #4
        mov r5, #48
        movw rr12, #button_names
        mov r1, #8
.b:     bbc r2, #0, .skip
        call draw_string
        add r4, #6
        br .nb
.skip:  call skip_string
.nb:    srl r2
        dbnz r1, .b
        bbc r3, #0, .nc
        call draw_string
        add r4, #6
        br .c
.nc:    call skip_string
.c:     bbc r3, #1, .nd
        call draw_string
        add r4, #6
        br .p
.nd:    call skip_string
.p:     movw rr0, #$FFFF
        call read3
        mov r5, #60
        mov r4, #4
        bbc r2, #0, .nopower
        call draw_string
        add r4, #6
        br .d
.nopower:
        call skip_string
.d:     bbc r2, #1, .touch
        call draw_string
.touch: movw rr0, #$FFFF
        call mux
        mov r4, #4              ; the touched cell
        mov r5, #88
        movw rr12, #str_touch
        call draw_string
        mov r8, #60
        mov r9, #88
        mov r10, #140
        mov r11, #8
        clr r12
        call box
        mov r0, INPUT_FLAGS
        push r0
        clr r0
        mov INPUT_FLAGS, r0
        call scan_matrix
        mov r4, r0              ; the code
        pop r0
        mov INPUT_FLAGS, r0
        mov r6, #INK
        mov r7, #PAPER
        cmp r4, #0
        br z, .none
        cmp r4, #$83
        br uge, .none
        mov r0, r4
        dec r0
        clr r1                  ; row
.r:     cmp r0, #13
        br c, .show
        sub r0, #13
        inc r1
        br .r
.show:  mov r4, #60
        mov r5, #88
        call draw_dec2
        add r4, #6
        mov r0, r1
        call draw_dec2
.none:  ret

; Skip the zero-terminated string at rr12.
skip_string:
        push r0
.s:     mov r0, (rr12)+
        cmp r0, #0
        br nz, .s
        pop r0
        ret

; 64 bytes of battery RAM as hex, 8 to a line: page SH_VIEW - 1 of F800-FFFF.
draw_battery:
        clr r2
        mov r3, SH_VIEW
        dec r3
        mult rr2, #64
        addw rr2, #$F800
        mov r5, #28
        mov r1, #8
.line:  mov r4, #4
        mov r0, r2
        call draw_hex2
        mov r0, r3
        call draw_hex2
        add r4, #6
        mov r6, #8
.byte:  push r6
        mov r6, #INK
        mov r0, (rr2)+
        call draw_hex2
        add r4, #3
        pop r6
        dbnz r6, .byte
        mov r6, #INK
        add r5, #12
        dbnz r1, .line
        ret

; ---------------------------------------------------------------- strings
str_title:      .db "OPEN BIOS", 0
str_menu_help:  .db "A GO B SAVES C SET D TEST M APPS", 0
str_empty:      .db "(EMPTY)", 0
str_cart:       .db "CART", 0
str_saves:      .db "SAVED GAMES", 0
str_saves_help: .db "A DELETE  B BACK", 0
str_confirm:    .db "A AGAIN TO DELETE  B BACK", 0
str_free:       .db "-- free --", 0
str_next:       .db "<", 0
str_settings:   .db "SETTINGS", 0
str_set_help:   .db "UP/DOWN PICK  L/R CHANGE  B OK", 0
str_l_start:    .db "Start with", 0
str_l_off:      .db "Auto power off", 0
str_l_year:     .db "Year", 0
str_l_month:    .db "Month", 0
str_l_day:      .db "Day", 0
str_l_hour:     .db "Hour", 0
str_l_min:      .db "Minute", 0
str_l_click:    .db "Key click", 0
str_off_word:   .db "off", 0
str_on_word:    .db "on", 0
str_menu_word:  .db "menu", 0
str_slot1:      .db "slot 1", 0
str_3min:       .db "3 min", 0
str_5min:       .db "5 min", 0
str_never:      .db "never", 0
str_19:         .db "19", 0
str_20:         .db "20", 0
str_test:       .db "TEST", 0
str_test_help:  .db "A BATTERY RAM  B BACK", 0
str_buttons:    .db "Buttons held:", 0
str_touch:      .db "Touch:", 0
button_names:   .db "UP", 0, "DOWN", 0, "LEFT", 0, "RIGHT", 0, "MENU", 0, "PAUSE", 0
                .db "SOUND", 0, "A", 0, "B", 0, "C", 0, "POWER", 0, "D", 0

font8:  .incbin "font8.bin"
