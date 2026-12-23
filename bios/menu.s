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
SH_REP = SH + 5                 ; input flags for the next event: 10 after a D-pad key, else 00
SH_TMP = SH + 8                 ; 8 bytes of number text

SETTINGS = $FFF0                ; battery RAM: "OB", start mode, auto-off mode
SET_START = SETTINGS + 2        ; 0 the menu, 1 the cart in slot 1
SET_OFF = SETTINGS + 3          ; 0 3 minutes, 1 5 minutes, 2 never
SET_CLICK = SETTINGS + 4        ; 1: the menu clicks on each key and touch
SET_HOURS12 = SETTINGS + 5      ; 1: the Clock shows 12-hour time (clock.s)
SET_INTRO = SETTINGS + 6        ; 1: no start-up intro at power-on (0, the default: the intro plays)
SET_MUSIC = SETTINGS + 7        ; the menu music: 0 the first tune (the default), 1 off, 2 and up the other tunes (music.s)
SET_ROWS = 11                   ; the settings screen's rows
SET_Y0 = 16                     ; the first row's y: 11 rows at a pitch of 12, the last text ends at y 144, where the help bar starts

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
        br nz, .no
        mov r0, MUS_STATE       ; the music armed: its click, on SG2, under the notes (music.s)
        cmp r0, #1
        br nz, .smp
        call mus_click
        br .no
.smp:   call svc_click          ; the music stopped: the click sample
.no:    pop r0
.done:  pop r1
        ret

; The shell screens' wait: the next event, with auto-repeat only while the D-pad is held, so a
; held A, B or touch acts once and does not carry into the next screen (docs/apps.md). Other
; events (timers) leave the mode as it is. Each screen clears SH_REP when it starts.
next_key:
        mov r0, SH_REP
        call next_event_with
        cmp r0, #$8F
        br nc, .done
        push r1
        clr r1
        cmp r0, #$83
        br c, .set
        cmp r0, #$87
        br nc, .set
        mov r1, #$10
.set:   mov SH_REP, r1
        pop r1
.done:  ret

; Power on a shell screen: off, as from the menu (the wake starts the menu again).
sh_power:
        call stop_refresh
        jmp svc_power_off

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
        mov SH_REP, r0
        call detect_carts
        mov r0, CART_PRESENT    ; start on a slot with a runnable cart
        bbs r0, #0, .draw
        bbc r0, #1, .draw
        mov r0, #1
        mov SH_SEL, r0
.draw:  call draw_menu
        movw rr0, #20
        call refresh
        call mus_start          ; the music (it goes on from one shell screen to the next)
.loop:  call next_key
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
        call launch_blink
        jmp shell_slot1
.s2:    bbs r1, #1, .go2
        jmp .loop
.go2:   call stop_refresh
        call launch_blink
        jmp shell_slot2

; A list's markers: '>' on row r2 of r1 rows (x 4, from y 20, 12 apart), ' ' on the others.
; draw_markers_at: rows from y r5, r8 apart. Keep every register.
draw_markers:
        push r5
        push r8
        mov r5, #20
        mov r8, #12
        call draw_markers_at
        pop r8
        pop r5
        ret
draw_markers_at:
        push r0
        push r3
        push r4
        push r5
        push r6
        push r7
        mov r6, #INK
        mov r7, #PAPER
        mov r4, #4
        clr r3
.row:   mov r0, #' '
        cmp r3, r2
        br nz, .d
        mov r0, #'>'
.d:     call draw_char
        add r5, r8
        inc r3
        cmp r3, r1
        br nz, .row
        pop r7
        pop r6
        pop r5
        pop r4
        pop r3
        pop r0
        ret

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

; Both slots: a frame (dark when selected), the icon (or our empty-slot picture), the title.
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
        call p3_slot1
        cmp r2, #0
        br z, .bank
        mov r0, SLOT2_BANK
        call p3_slot2
.bank:  mov r1, r0
        mov r0, CART_PRESENT    ; a cart that can't run from this slot isn't shown (spec 2.1)
        cmp r2, #0
        br nz, .run2
        bbs r0, #0, .shown
        br .hide
.run2:  bbs r0, #1, .shown
.hide:  clr r1
.shown: cmp r1, #0
        br nz, .cart
        movw rr12, #str_empty
        call draw_string
        mov DMBR, #5            ; our empty-slot picture: sheet 05, line 0, position 0 (art.rs)
        clr r0
        mov DMY1, r0
        mov DMX1, r0
        br .pic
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
.pic:   mov DMDY, #63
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
.done:  call p3_slot1
        ret

; ---------------------------------------------------------------- the save manager
; The ten records, most recently used first. A deletes (press it twice), C sends over the link
; (then C the selected one, A all), D takes them in (savelink.s), B goes back.
saves:  call stop_refresh
        clr r0
        mov SH_SEL, r0
        mov SH_REP, r0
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
        call mus_start
.loop:  call next_key
        cmp r0, #EV_POWER
        jmp z, sh_power
        cmp r0, #$8C
        jmp z, menu
        cmp r0, #$83
        br z, .up
        cmp r0, #$84
        br z, .down
        cmp r0, #$8D            ; C (send) and D (get): over the link (savelink.s)
        br z, .link
        cmp r0, #$8E
        br z, .link
        cmp r0, #$8B
        br nz, .loop
        mov r1, SH_CONFIRM      ; A: ask, then delete; after C, send them all
        cmp r1, #2
        br z, .link
        cmp r1, #0
        br nz, .delete
        mov r0, #1
        mov SH_CONFIRM, r0
        br .draw
.delete:
        call delete_record
        br .cancel
.up:    mov r0, SH_SEL
        cmp r0, #0
        br z, .sel
        dec r0
        br .sel
.down:  mov r0, SH_SEL
        cmp r0, #RECORD_COUNT - 1
        br z, .sel
        inc r0
.sel:   mov SH_SEL, r0          ; a move redraws only the markers (and the help line when a
        mov r2, r0              ;   question is cancelled), not the screen: no flash
        mov r1, #RECORD_COUNT
        call draw_markers
        mov r0, SH_CONFIRM
        cmp r0, #0
        br z, .loop
        clr r0
        mov SH_CONFIRM, r0
        movw rr12, #str_saves_help
        call help
        br .loop
.cancel:
        clr r0
        mov SH_CONFIRM, r0
        jmp .draw
.link:  push MMU3
        mov MMU3, #LINK_BANK
        call saves_link
        pop MMU3
        cmp r0, #EV_POWER
        jmp z, sh_power
        cmp r0, #1
        jmp z, .loop
        jmp .draw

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
        mov r1, CART_PRESENT    ; only carts runnable where they are (spec 2.1)
        mov r0, SLOT1_BANK
        bbs r1, #0, .t1
        clr r0
.t1:    call p3_slot1
        call .try
        mov r0, SLOT2_BANK
        bbs r1, #1, .t2
        clr r0
.t2:    call p3_slot2
        call .try
        call p3_slot1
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

; Before a launch from the menu, on the console's schedule from the touch (spec 2.5, 2.6): a
; click LAUNCH_CLICK ticks after the touch is taken (our 4E click, as long as the console's),
; then LAUNCH_AFTER ticks from the click's start and LAUNCH_X cycles to the launch's tick
; restart (launch_tick). Input timed for the console's launch (test scripts, fixtures) then
; lands on the same frames of the cart's life under ours. Meanwhile the chosen slot's frame
; blinks (its four edges, so the icon inside is kept): our own design; the console's screen
; stays still here (spec 2.5). LAUNCH_CLICK ticks and LAUNCH_CLICK_X cycles from our touch
; put the click's start on the spec's standard run (stylus down at frame 1200, click at
; 112,428,259: the 7 frames before the touch is taken plus 682,282 cycles).
LAUNCH_CLICK = 46
LAUNCH_CLICK_X = 13342
LAUNCH_AFTER = 173
LAUNCH_X = 6535
BLINK = SH + 8                  ; the frame's colour now
; The music costs the launch (all but a cycle or two) nothing. The hook runs on every tick but the
; key-scan one, whose cost is the same with or without it except for the music's own call of the
; hook there (musicstub.s) and mus_stop above: the foreground sees the key that much later and
; blink_to's polling loop (79 cycles a pass with no tick between) starts that much later. Padded
; to a whole number of passes, the loop's phase against the ticks is the one it had before the
; music, and the click and the launch after it fall on the same cycles (measured against a build
; without the music, taps at frames 1200-1230 with Lights Out: 0, +-2 cycles from where the
; processor wakes from halt). The key click (Settings > Key click on) plays on SG2 under the
; music's hook, so it leaves the tick grid alone and the launch is the same with it or without.
MUSIC_PAD = 57
launch_blink:
        mov r0, #INK
        mov BLINK, r0
        mov r6, TICKS
        call mus_stop           ; the music off and the sound hardware as a cart expects it, after
        cyc MUSIC_PAD           ;   the tick count is read (a tick may pass meanwhile: blink_to counts it)
        movw rr4, #0
        mov r7, #1
        movw rr2, #LAUNCH_CLICK
        call blink_to
        stall LAUNCH_CLICK_X - 5     ; the flag test the duck had took 5 cycles over its allowance; kept
        mov r6, TICKS
        call svc_click
        movw rr4, #0
        movw rr2, #LAUNCH_AFTER
        call blink_to
        stall LAUNCH_X
        ret

; Wait until rr4 (ticks counted from TICKS through r6) reaches rr2; every 27 ticks (r7 counts
; them) the chosen slot's frame changes colour.
blink_to:
.more:  mov r0, TICKS
        mov r1, r0
        sub r1, r6
        mov r6, r0
        add r5, r1
        adc r4, #0
.each:  cmp r1, #0
        br z, .cmp
        dec r1
        dbnz r7, .each
        mov r7, #27
        call blink_frame
        br .each
.cmp:   cmp r4, r2
        br c, .more
        br nz, .done
        cmp r5, r3
        br c, .more
.done:  ret

blink_frame:
        pushw rr8
        pushw rr10
        push r12
        mov r0, BLINK
        xor r0, #INK ^ 1        ; the light shade of an unselected slot, or ink
        mov BLINK, r0
        mov r12, r0
        mov r8, #12             ; the slot's frame: x 12 or 108, y 24, 80 x 80, 4 wide
        mov r0, SH_SEL
        cmp r0, #0
        br z, .x
        mov r8, #108
.x:     mov r9, #24             ; top
        mov r10, #80
        mov r11, #4
        call box
        mov r9, #100            ; bottom
        call box
        mov r9, #28             ; left
        mov r10, #4
        mov r11, #72
        call box
        add r8, #76             ; right
        call box
        pop r12
        popw rr10
        popw rr8
        ret

; The machine as a cart finds it at the start message (spec 2.4), set just after the start
; screen with interrupts off; launch (shell.s, bank 2) then sets the stack and enables them.
start_state:
        movw rr2, $4002
        movw CART_ENTRY, rr2
        mov r1, $4001
        mov LAUNCH_BANK, r1
        mov r0, #4
        mov ACTIVE_APP, r0
        di
        mov LCH, #$07
        mov LCV, #$27
        mov LCDC, #$B0
        mov DMPL, #$E4
        mov SGC, #0
        mov MMU3, #0
        mov MMU4, #3
        mov r0, #4
        mov INPUT_FLAGS, r0
        nops 2                  ; 00BC bit 0 stays as the store check left it (spec 1.7); the 4
                                ;   cycles a bset took, so the launch keeps the console's timing
        clr r0
        mov SYS_FLAGS, r0
        call svc_systimer_restart2
        call queue_clear        ; the queue is empty at the start message
        bset TEXT_FLAGS, #6     ; as the start screen's drawing leaves it
        mov IE0, #0
        mov IE1, #$50
        ret

; The cartridge-start screen, between the launch init and the start message, on the
; console's schedule from the tick restart before the init (spec 2.5, "The tick at the start
; message"; 2.6): 263 ticks; then Timer1 paced as a sample of START_N1 samples (231 ticks);
; its end's early tick and 86 regular ones, up to tick 581 (the standard run's 803, not 802);
; paced as START_N2 samples (172 ticks), whose end restarts the tick; up to
; tick 803; then START_X3 cycles to the start. A cart then finds the tick counter and the
; tick's phase as it would under the console's BIOS. The title of the cart whose header is
; mapped at MMU2, and a bar that fills (a pixel every 5 ticks). In: r3 = TICKS at the restart.
; The figures are the spec's (263 P + 9,483; 6,448,071 long; 86 P + 449 after the first's end;
; 4,821,974 long; 49 P + 10,047), less our own measured overheads; the paced stretches run
; about 691.3 cycles a sample after a 2,360-cycle start, so their counts differ from the
; console's N by a few.
START_X1 = 9149                 ; cycles from tick 263 to the first paced stretch
START_N1 = 9324                 ; its samples
START_X2 = 37                   ; cycles from tick 581 to the second
START_N2 = 6972
START_X3 = 9081                 ; cycles from tick 803 to the start message
; The DAC level each paced stretch ends at. Its stop ramps the DAC down from there at 32 cycles
; a level before the early tick that follows (spec 2.5, rule 5): about 292 + 32 x level cycles
; after the restart. Spec 2.5 has that tick at +3,099 after the first and +3,419 after the last.
START_E1 = $58
START_E2 = $62
start_screen:
        and r1, #$C0            ; the launched slot (r1, shell.s launch): P3 bits 6-7 only, the
        mov r2, P3              ;   rest as it reads (a cart's init may have changed its lines)
        and r2, #$3F
        or r2, r1
        mov P3, r2
        push r3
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
        mov r10, #1
        pop r6                  ; r6 = the last count seen, rr4 = ticks since the restart
        movw rr4, #0
        mov r7, #5
        movw rr2, #263
        call ticks_exact
        stall START_X1
        movw rr0, #START_N1
        call pace_start
        mov r0, #START_E1
        call glide_to
        movw rr2, #581
        call ticks_exact
        stall START_X2
        movw rr0, #START_N2
        call pace_start
        mov r0, #START_E2
        call glide_to
        movw rr2, #803
        call ticks_exact
        stall START_X3
        ret

; At power-on: the tick's history as the console's BIOS gives it while its intro and menu
; samples play (spec 2.5, "The tick at the start message"): its last menu sample ends at
; cycle 41,286,372 (frame 445) with the tick restarted and 0112 = CA, and a tick follows about
; 4,900 cycles later. After that the tick runs regularly under both BIOSes, so a cart launched
; later finds the same count and phase. boot_irq (bank 5) counts BOOT_TICKS regular ticks,
; waits BOOT_WAIT cycles, then does the restart.
; The tick starts after the carts' power-on init and the store check's late clear, which on blank
; extended RAM now take 166,891 cycles more than before the check (store.s): 1511 ticks and a shorter
; wait (1517 ticks and 25,104 before it) keep the restart at the same cycle (41.29 million).
BOOT_TICKS = 1511
BOOT_WAIT = 21288
; The ticks left are kept in rr10 of the system tick's register bank (48, spec 1.5), which the
; tick, the timers and the tone hook never use.
boot_tick:
        push PS1
        di
        push PS0
        mov PS0, #SYSTICK_PS0
        movw rr10, #BOOT_TICKS
        pop PS0
        movw rr0, #boot_irq
        movw VEC_TIMER1, rr0
        mov BANK_TIMER1, #PACE_BANK
        pop PS1
        ret

; The tick restarted just before the launch init, as the console's Cartridge application does
; (spec 2.5): Timer1 back to the system tick's rate from 0, the dividers reloaded (and the
; power-on handler, if it still runs, replaced by the system tick). Out: r2 = TICKS then, for the start screen.
LAUNCH_INIT = 2000
launch_tick:
        push PS1
        di
        call timer1_normal
        movw rr2, VEC_TIMER1    ; a launch before frame 446: the power-on count stops here
        cmpw rr2, #boot_irq
        br nz, .own
        movw rr2, #systick
        movw VEC_TIMER1, rr2
        mov BANK_TIMER1, #KERNEL_BANK
.own:
        mov r2, TICKS
        stall LAUNCH_INIT       ; the init about 2,200 cycles after the restart (spec 2.5)
        pop PS1
        ret

; Pace Timer1 as a sample of rr0 samples does, without playing anything: the player's rate,
; the system tick every 40 samples (the first after 118), and at the end the player's stop
; (the tick restarted). The start screen runs its time this way, so a cart finds the tick
; counter and phase it would after the console's start-screen samples. pace_irq is in bank 5.
pace_start:
        push PS1
        di
        bbs SYS_FLAGS, #1, .strm  ; a sample or stream the cart's init started: stopped first,
        bbc SYS_FLAGS, #0, .idle  ;   as 33 does, so the pace saves the system tick to put back
        br .stop
.strm:  and SGC, #$FC
.stop:  call sample_stop
.idle:  pushw rr0
        call sample_start
        push PS0
        mov PS0, #TICK_PS0
        pop r0                  ; bank 38: r0 = the caller's PS0; rr2 = samples left
        popw rr2
        push r0
        movw rr12, #pace_irq
        movw VEC_TIMER1, rr12
        mov BANK_TIMER1, #PACE_BANK
        pop PS0
        pop PS1
        ret

; While a stretch paces Timer1 (nothing plays): the DAC down from where the start's ramp-up left
; it to r0, a level about every 500 cycles, so the stop's ramp starts from r0. Muted (sound
; off), the level is set at once: the console's player writes it muted too (spec 6). With a
; tone on the stop does not ramp, so nothing is done. At most 255 steps (a tone sequencer note
; can set the DAC again). Foreground only, so the pacing's timing is not touched. Keeps r1.
glide_to:
        push r1
        mov r1, SGC
        and r1, #7
        br nz, .done
        bbc SYS_FLAGS2, #5, .glide
        mov SGDA, r0
        br .done
.glide: mov r1, #$FF
.lvl:   cmp r0, SGDA
        br nc, .done
        dec SGDA
        stall 500
        dbnz r1, .lvl
.done:  pop r1
        ret

; ticks_to up to tick rr2 - 1, then tick rr2 waited for in halt: the wait ends a fixed time
; after that tick (unless another handler is running then), whatever the foreground (the bar)
; was doing, so what follows starts on the same cycle every time. The test and the halt run
; with interrupts off, so a tick cannot slip in between them; a pending request still wakes
; halt (as in dma_run), and is taken at the ei. Another interrupt only wakes it to halt again.
; TICKS then runs one ahead of r6, which the next ticks_to counts. If ticks_to returns past
; tick rr2 - 1 already (a very long init), there is no halt.
ticks_exact:
        decw rr2
        call ticks_to
        cmp r4, r2
        br nz, .late
        cmp r5, r3
        br nz, .late
        mov r0, TICKS
.wait:  di
        cmp r0, TICKS
        br nz, .out
        halt
        ei
        br .wait
.out:   ei
.late:  ret

; Wait until rr4 (ticks since the restart, counted from TICKS through r6) reaches rr2, the bar
; at r8-r12 growing a pixel every 5 ticks (r7 counts them).
ticks_to:
.more:  mov r0, TICKS
        mov r1, r0
        sub r1, r6              ; ticks since the last look
        mov r6, r0
        add r5, r1
        adc r4, #0
.grow:  cmp r1, #0
        br z, .cmp
        dec r1
        dbnz r7, .grow
        mov r7, #5
        cmp r10, #161
        br z, .grow
        call box
        inc r10
        br .grow
.cmp:   cmp r4, r2
        br c, .more
        br nz, .done
        cmp r5, r3
        br c, .more
.done:  ret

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
; Up/Down choose a row, Left/Right change it, B saves and goes back. On the name row, A or
; Left/Right open the name editor.
NAME_ROW = 8
settings:
        clr r0
; The same, starting on row r0.
settings_on:
        mov SH_ITEM, r0
        call stop_refresh
        clr r0
        mov SH_REP, r0
        call load_settings
.draw:  movw rr12, #str_settings
        call screen
        call draw_settings
.help:  movw rr12, #str_set_help
        mov r0, SH_ITEM
        cmp r0, #NAME_ROW
        br nz, .h
        movw rr12, #str_set_help_name
.h:     call help
        call mus_start
.loop:  call next_key
        cmp r0, #EV_POWER
        jmp z, sh_power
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
        cmp r0, #$8B
        br z, .a
        br .loop
.back:  call apply_settings
        jmp menu
.up:    mov r0, SH_ITEM
        cmp r0, #0
        br z, .loop
        dec r0
        br .item
.down:  mov r0, SH_ITEM
        cmp r0, #SET_ROWS - 1
        br z, .loop
        inc r0
.item:  mov r3, SH_ITEM          ; a move redraws only the markers, and the help line when
        mov SH_ITEM, r0         ;   it changes (on or off the name row): no flash
        mov r2, r0
        mov r1, #SET_ROWS
        mov r5, #SET_Y0
        mov r8, #12
        call draw_markers_at
        cmp r3, #NAME_ROW
        br z, .help
        cmp r0, #NAME_ROW
        br z, .help
        br .loop
.a:     mov r0, SH_ITEM
        cmp r0, #NAME_ROW
        br nz, .loop
        jmp name_edit
.less:  mov r2, #$FF
        br .change
.more:  mov r2, #1
.change:
        mov r0, SH_ITEM
        cmp r0, #NAME_ROW
        jmp z, name_edit
        cmp r0, #SET_ROWS - 1   ; the Music row (the last): the tunes, then off; at once (music.s)
        br nz, .gen
        call mus_step
        br .redraw
.gen:   call change_setting
.redraw:
        mov r3, SH_ITEM         ; clear that row's value and draw the list over itself
        mult rr2, #12
        add r3, #SET_Y0
        mov r9, r3
        mov r8, #110
        mov r10, #90
        mov r11, #8             ; the text height only: row 10 sits just over the help bar
        mov r12, #PAPER
        call box
        mov r6, #INK
        mov r7, #PAPER
        call draw_settings
        jmp .loop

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
        mov r0, SH_ITEM         ; the minute: the seconds start again from 0
        cmp r0, #6
        br nz, .x
        clr r0
        mov CLOCK + 5, r0
.x:     ret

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
        .dw 0                   ; the name row: its editor, not a number
        .db 0, 0
        .dw SET_INTRO
        .db 0, 1
        .dw SET_MUSIC           ; its own order (music_step, music.s)
        .db 0, MUSIC_TUNES

draw_settings:
        mov r5, #SET_Y0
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
.off:   cmp r1, #NAME_ROW
        br nz, .click
        movw rr12, #str_none
        call name_len
        br z, .str
        call draw_name
        br .nextrow
.click: cmp r1, #7
        br nz, .notclick
        movw rr12, #str_off_word
        mov r0, SET_CLICK
        cmp r0, #1
        br nz, .str
        movw rr12, #str_on_word
        br .str
.notclick:
        cmp r1, #9              ; the intro: "on" unless turned off
        br c, .n1
        br nz, .tune
        movw rr12, #str_on_word
        mov r0, SET_INTRO
        cmp r0, #1
        br nz, .str
        movw rr12, #str_off_word
        br .str
.tune:  call mus_name           ; the music (row 10): the tune's name, or "off" (music.s)
        movw rr12, #SH_TMP
        br .str
.n1:    cmp r1, #1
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
        call draw_year
        br .nextrow
.dec:   call draw_dec2
.nextrow:
        add r5, #12
        inc r1
        cmp r1, #SET_ROWS
        jmp nz, .row
        ret

; The clock's year r0 (counted from 1980) as four digits; r4 moves on. Keeps r0.
draw_year:
        push r0
        add r0, #80
        movw rr12, #str_19
        cmp r0, #100
        br c, .c
        sub r0, #100
        movw rr12, #str_20
.c:     call draw_string
        call draw_dec2
        pop r0
        ret

setting_labels:
        .dw str_l_start, str_l_off, str_l_year, str_l_month, str_l_day, str_l_hour, str_l_min
        .dw str_l_click, str_l_name, str_l_intro, str_l_music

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
        mov SET_HOURS12, r0
        mov SET_INTRO, r0
        mov SET_MUSIC, r0
.ok:    mov r0, SET_INTRO       ; anything but 1 is "on": 0
        cmp r0, #2
        br c, .intro
        clr r0
        mov SET_INTRO, r0
.intro: mov r0, SET_MUSIC       ; a tune's number, or 1 (off); else the first tune: 0
        cmp r0, #MUSIC_TUNES + 1
        br c, .music
        clr r0
        mov SET_MUSIC, r0
.music: call name_len           ; a name that isn't valid is cleared
        br nz, .done
        call name_erase
.done:  ret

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

; ---------------------------------------------------------------- your name
; Kept in battery RAM at NAME (defs.s; docs/apps.md, Battery RAM): up to 10 characters 20-7E,
; the first not a space, then 00s. The greeting at power-on and the Terminal use it.

; r0 = the stored name's length, 0 if there is none or it isn't valid; Z set if 0. Keeps the
; other registers.
name_len:
        pushw rr2
        pushw rr4
        movw rr2, #NAME
        clr r0
        mov r5, #NAME_SIZE
        mov r4, @rr2            ; the first character: 21-7E
        cmp r4, #$21
        br c, .bad
.ch:    mov r4, (rr2)+
        cmp r4, #0
        br z, .pad
        cmp r4, #$20
        br c, .bad
        cmp r4, #$7F
        br nc, .bad
        inc r0
        dbnz r5, .ch
        br .done
.pad:   dec r5                  ; after the first 00, only 00s
        br z, .done
.p:     mov r4, (rr2)+
        cmp r4, #0
        br nz, .bad
        dbnz r5, .p
        br .done
.bad:   clr r0
.done:  popw rr4
        popw rr2
        cmp r0, #0
        ret

; No name: NAME all 00. Leaves r0 = 0.
name_erase:
        pushw rr2
        push r1
        movw rr2, #NAME
        clr r0
        mov r1, #NAME_SIZE
.z:     mov (rr2)+, r0
        dbnz r1, .z
        pop r1
        popw rr2
        ret

; Draw the stored name at r4, r5; r4 moves past it. Keeps the other registers.
draw_name:
        push r0
        push r1
        pushw rr2
        call name_len
        mov r1, r0
        cmp r1, #0
        br z, .done
        movw rr2, #NAME
.ch:    mov r0, (rr2)+
        call draw_char
        add r4, #6
        dbnz r1, .ch
.done:  popw rr2
        pop r1
        pop r0
        ret

; r4 = the column that centres r1 characters on the screen.
centre_x:
        mov r4, #100
        sub r4, r1
        sub r4, r1
        sub r4, r1
        ret

; Draw the zero-terminated string at rr12 centred on row r5.
draw_centred:
        movw rr2, rr12
        clr r1
.n:     mov r0, (rr2)+
        cmp r0, #0
        br z, .x
        inc r1
        br .n
.x:     call centre_x
        jmp draw_string

; The name editor, from the settings' name row. A touch keyboard of 52 keys on touch rows 6-9,
; as the Terminal's; the D-pad moves a highlight over it and A presses the key under it. B
; deletes, C switches between capitals and small letters, Menu leaves without saving, and the
; OK key saves (an empty name: none).
NM_BUF = $0310                  ; the name being edited (10 bytes), in cart RAM after SH
NM_LEN = NM_BUF + NAME_SIZE     ; its length
NM_SEL = NM_LEN + 1             ; the highlighted key (0-51)
NM_LOWER = NM_LEN + 2           ; 1: letters are small
NM_REP = NM_LEN + 3             ; input flags for the next event: 10 after a D-pad move
name_edit:
        movw rr2, #NAME
        movw rr4, #NM_BUF
        mov r1, #NAME_SIZE
.cp:    mov r0, (rr2)+
        mov (rr4)+, r0
        dbnz r1, .cp
        call name_len
        mov NM_LEN, r0
        clr r0
        mov NM_SEL, r0
        mov NM_LOWER, r0
        mov NM_REP, r0
        movw rr12, #str_name_title
        call screen
        mov r5, #24
        movw rr12, #str_name_hint1
        call draw_centred
        mov r5, #36
        movw rr12, #str_name_hint2
        call draw_centred
        mov r5, #80
        movw rr12, #str_name_keys
        call draw_centred
        call nm_keyboard
        call nm_field
.loop:  mov r0, NM_REP
        call next_event_with
        clr r1
        mov NM_REP, r1
        cmp r0, #EV_POWER
        jmp z, .power
        cmp r0, #$87            ; Menu: leave, nothing saved
        jmp z, .leave
        cmp r0, #$8B            ; A: the highlighted key
        br z, .a
        cmp r0, #$8C            ; B: delete
        jmp z, .del
        cmp r0, #$8D            ; C: capitals or small letters
        jmp z, .case
        cmp r0, #$83
        br c, .touch
        cmp r0, #$87
        br nc, .loop
        mov r1, #$10            ; the D-pad (auto-repeat)
        mov NM_REP, r1
        call nm_move
        br .loop
.touch: sub r0, #1 + 6 * 13     ; touch rows 6-9: keys 0-51; above them, nothing
        br c, .loop
        mov r1, NM_SEL          ; the key touched is highlighted, then pressed
        mov NM_SEL, r0
        push r0
        call nm_key_draw
        pop r1
        call nm_key_draw
.a:     mov r1, NM_SEL
        call nm_key_code
        cmp r0, #1
        jmp z, .case
        cmp r0, #8
        jmp z, .del
        cmp r0, #$0D
        br z, .ok
        mov r1, NM_LEN          ; a character, if there's room (and not a space first)
        cmp r1, #NAME_SIZE
        jmp z, .loop
        cmp r0, #' '
        br nz, .add
        cmp r1, #0
        jmp z, .loop
.add:   clr r2
        mov r3, r1
        addw rr2, #NM_BUF
        mov @rr2, r0
        inc r1
        mov NM_LEN, r1
        call nm_field
        jmp .loop
.del:   mov r1, NM_LEN
        cmp r1, #0
        jmp z, .loop
        dec r1
        mov NM_LEN, r1
        call nm_field
        jmp .loop
.case:  mov r0, NM_LOWER
        xor r0, #1
        mov NM_LOWER, r0
        call nm_keyboard
        jmp .loop
.ok:    mov r1, NM_LEN          ; spaces at the end go
        cmp r1, #0
        br z, .store
        clr r2
        mov r3, r1
        addw rr2, #NM_BUF - 1
        mov r0, @rr2
        cmp r0, #' '
        br nz, .store
        dec r1
        mov NM_LEN, r1
        br .ok
.store: movw rr2, #NM_BUF       ; into battery RAM, 00-padded
        movw rr4, #NAME
        mov r6, NM_LEN
        mov r1, #NAME_SIZE
.st:    clr r0
        cmp r6, #0
        br z, .put
        dec r6
        mov r0, (rr2)+
.put:   mov (rr4)+, r0
        dbnz r1, .st
.leave: mov r0, #NAME_ROW
        jmp settings_on
.power: jmp svc_power_off

; The name as it stands, in its frame, with an underline where the next character goes.
nm_field:
        mov r8, #64
        mov r9, #52
        mov r10, #72
        mov r11, #16
        mov r12, #INK
        call box
        mov r8, #65
        mov r9, #53
        mov r10, #70
        mov r11, #14
        clr r12
        call box
        mov r4, #70
        mov r5, #56
        mov r6, #INK
        mov r7, #PAPER
        movw rr2, #NM_BUF
        mov r1, NM_LEN
        cmp r1, #0
        br z, .cur
.ch:    mov r0, (rr2)+
        call draw_char
        add r4, #6
        dbnz r1, .ch
.cur:   mov r0, NM_LEN
        cmp r0, #NAME_SIZE
        br z, .done
        mov r0, #'_'
        call draw_char
.done:  ret

; The whole keyboard: the gaps in ink, then each key.
nm_keyboard:
        clr r8
        mov r9, #96
        mov r10, #200
        mov r11, #64
        mov r12, #INK
        call box
        clr r1
.key:   call nm_key_draw
        inc r1
        cmp r1, #52
        br nz, .key
        ret

; Draw key r1 (0-51): ink on light, or light on ink while it is highlighted. Keeps r1.
nm_key_draw:
        push r1
        clr r2                  ; r2 = row, r3 = column
        mov r3, r1
.row:   cmp r3, #13
        br c, .cell
        sub r3, #13
        inc r2
        br .row
.cell:  clr r14
        mov r15, r3
        mov r0, nm_key_x(rr14)
        mov r8, r0
        inc r8
        addw rr14, #1
        mov r0, nm_key_x(rr14)
        mov r10, r0
        sub r10, r8
        mov r9, r2
        swap r9
        add r9, #97
        mov r11, #14
        mov r12, #1
        mov r6, #INK
        mov r7, #1
        mov r0, NM_SEL
        cmp r0, r1
        br nz, .c
        mov r12, #INK
        mov r6, #PAPER
        mov r7, #INK
.c:     call box
        mov r4, r8              ; its label
        mov r5, r9
        add r5, #3
        call nm_key_code
        cmp r0, #$21
        br c, .special
        add r4, #4
        call draw_char
        br .done
.special:
        add r4, #1
        movw rr12, #str_nm_bs
        cmp r0, #8
        br z, .s
        movw rr12, #str_nm_ok
        cmp r0, #$0D
        br z, .s
        movw rr12, #str_nm_sp
        cmp r0, #' '
        br z, .s
        movw rr12, #str_nm_small
        mov r0, NM_LOWER
        cmp r0, #0
        br z, .s
        movw rr12, #str_nm_caps
.s:     call draw_string
.done:  mov r6, #INK
        mov r7, #PAPER
        pop r1
        ret

; r0 = key r1's code: a character, or 01 (case), 08 (delete), 0D (OK). Letters are small while
; NM_LOWER is set.
nm_key_code:
        clr r14
        mov r15, r1
        mov r0, nm_keys(rr14)
        cmp r0, #'A'
        br c, .done
        cmp r0, #'Z' + 1
        br nc, .done
        push r1
        mov r1, NM_LOWER
        cmp r1, #0
        pop r1
        br z, .done
        or r0, #$20
.done:  ret

; The D-pad r0 (83-86) moves the highlight: Up and Down by a row, Left and Right by a key,
; wrapping round.
nm_move:
        mov r1, NM_SEL
        mov r2, r1
        cmp r0, #$83
        br nz, .dn
        sub r2, #13
        br nc, .set
        add r2, #52
        br .set
.dn:    cmp r0, #$84
        br nz, .lf
        add r2, #13
        cmp r2, #52
        br c, .set
        sub r2, #52
        br .set
.lf:    cmp r0, #$85
        br nz, .rt
        cmp r2, #0
        br nz, .l
        mov r2, #52
.l:     dec r2
        br .set
.rt:    inc r2
        cmp r2, #52
        br c, .set
        clr r2
.set:   mov NM_SEL, r2
        push r2
        call nm_key_draw        ; r1, the old one, plain
        pop r1
        jmp nm_key_draw

; Each key column's left edge (13 columns of about 15.4 pixels, as the touch cells), and 200.
nm_key_x:
        .db 0, 15, 30, 46, 61, 76, 92, 107, 123, 138, 153, 169, 184, 200
nm_keys:
        .db "ABCDEFGHIJKLM"
        .db "NOPQRSTUVWXYZ"
        .db "0123456789-._"
        .db 1, " !?&+", $27, "@#*/", 8, $0D

; ---------------------------------------------------------------- the greeting
; At power-on and at the wake, if a name is set: good morning, afternoon or evening, the name,
; and the date and time, for about two seconds. A key or a touch ends it sooner.
; At power-on (shell.s), before the greeting: the start-up intro (intro.s, kernel bank INTRO_BANK at
; MMU3) unless Settings turned it off. A key or touch that ends it is used up; Power turns off.
power_on_show:
        mov r0, SET_INTRO
        cmp r0, #1
        br z, welcome
        push MMU3
        mov MMU3, #INTRO_BANK
        call intro
        pop MMU3
        cmp r0, #EV_POWER
        br nz, welcome
        jmp svc_power_off

welcome:
        call name_len
        br nz, .named
        ret
.named: mov r1, r0              ; the name's length
        push r1
        movw rr12, #str_title
        call screen
        movw rr12, #str_morning
        mov r0, CLOCK + 3
        cmp r0, #5
        br c, .eve
        cmp r0, #12
        br c, .g
        movw rr12, #str_afternoon
        cmp r0, #18
        br c, .g
.eve:   movw rr12, #str_evening
.g:     mov r5, #52
        call draw_centred
        pop r1
        mov r5, #68
        call centre_x
        call draw_name
        mov r4, #46             ; "dd Mon yyyy  hh:mm", 18 characters
        mov r5, #100
        mov r0, CLOCK + 2
        call draw_dec2
        add r4, #6
        mov r0, CLOCK + 1
        cmp r0, #13
        br c, .m
        mov r0, #1
.m:     cmp r0, #0
        br nz, .mon
        inc r0
.mon:   dec r0
        clr r2
        mov r3, r0
        mult rr2, #3
        addw rr2, #str_months
        mov r1, #3
.ml:    mov r0, (rr2)+
        call draw_char
        add r4, #6
        dbnz r1, .ml
        add r4, #6
        mov r0, CLOCK
        call draw_year
        add r4, #12
        mov r0, CLOCK + 3
        call draw_dec2
        mov r0, #':'
        call draw_char
        add r4, #6
        mov r0, CLOCK + 4
        call draw_dec2
        movw rr0, #40           ; about two seconds (the timers count about 20 a second)
        call refresh
.wait:  clr r0
        call next_event_with
        call is_refresh
        br z, .over
        cmp r0, #EV_POWER
        br z, .power
        cmp r0, #$8F
        br nc, .wait
        jmp stop_refresh        ; a key or touch
.over:  mov r0, #$FF            ; the timer has run out: nothing to stop
        mov SH_TIMER, r0
        ret
.power: call stop_refresh
        jmp svc_power_off

; ---------------------------------------------------------------- test screen
; Shows the buttons held and the touched cell, live; A shows battery RAM instead, Up/Down page
; through it; C runs the link loopback test and shows its result; B goes back.
LINK_VIEW = $FF                 ; SH_VIEW while the link test's result is shown
test:   call stop_refresh
        call mus_start          ; the music plays on here too (it is running: kept as it is)
        clr r0
        mov SH_VIEW, r0
        mov SH_REP, r0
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
.loop:  call next_key
        call is_refresh
        br z, .update
        cmp r0, #EV_POWER
        jmp z, sh_power
        cmp r0, #$8C
        br z, .back
        mov r1, SH_VIEW
        cmp r0, #$8B
        br z, .toggle
        cmp r0, #$8D            ; C: the link loopback
        br z, .link
        cmp r1, #0
        br z, .loop
        cmp r1, #LINK_VIEW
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
.link:  call stop_refresh
        mov r0, #LINK_VIEW
        mov SH_VIEW, r0
        movw rr12, #str_test
        call screen
        mov r4, #4
        mov r5, #32
        movw rr12, #str_link_wait
        call draw_string
        push MMU3               ; the test is in its own bank (linktest.s)
        mov MMU3, #LINK_BANK
        call link_test
        pop MMU3
        jmp .draw
.back:  call stop_refresh
        jmp menu

draw_test:
        mov r6, #INK
        mov r7, #PAPER
        mov r0, SH_VIEW
        cmp r0, #LINK_VIEW
        jmp z, draw_link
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

; ---------------------------------------------------------------- link loopback
; The test itself (link_test and what it calls) is in kernel bank LINK_BANK, at MMU3 (linktest.s):
; bank 3 is full. Its result, left here for draw_link:
LINK_RES = SH + 6               ; bit 0 DTR wrong, bit 1 RTS wrong, bit 7 a wrong byte came back
LINK_GOT = SH + 7               ; bytes that came back right, before the first that didn't
LINK_COUNT = 8

; The link test's result.
draw_link:
        mov r4, #4
        mov r5, #32
        movw rr12, #str_link_title
        call draw_string
        mov r4, #4              ; Bytes: n/8, then OK, WRONG or NO REPLY
        mov r5, #52
        movw rr12, #str_link_data
        call draw_string
        mov r0, LINK_GOT
        add r0, #'0'
        call draw_char
        add r4, #6
        mov r0, #'/'
        call draw_char
        add r4, #6
        mov r0, #'0' + LINK_COUNT
        call draw_char
        add r4, #12
        mov r1, LINK_RES
        mov r0, LINK_GOT
        movw rr12, #str_link_ok
        cmp r0, #LINK_COUNT
        br z, .d
        movw rr12, #str_link_wrong
        bbs r1, #7, .d
        movw rr12, #str_link_none
.d:     call draw_string
        mov r4, #4
        mov r5, #64
        movw rr12, #str_link_dtr
        call draw_string
        movw rr12, #str_link_ok
        bbc r1, #0, .dtr
        movw rr12, #str_link_bad
.dtr:   call draw_string
        mov r4, #4
        mov r5, #76
        movw rr12, #str_link_rts
        call draw_string
        movw rr12, #str_link_ok
        bbc r1, #1, .rts
        movw rr12, #str_link_bad
.rts:   call draw_string
        mov r4, #4
        mov r5, #100
        movw rr12, #str_link_plug1
        call draw_string
        mov r4, #4
        mov r5, #112
        movw rr12, #str_link_plug2
        jmp draw_string

; ---------------------------------------------------------------- strings
str_title:      .db "COMplete", 0      ; the BIOS's name: the title bar and the intro's wordmark
str_menu_help:  .db "A GO B SAVES C SET D TEST M APPS", 0
str_empty:      .db "(EMPTY)", 0
str_cart:       .db "CART", 0
str_saves:      .db "SAVED GAMES", 0
str_saves_help: .db "A DELETE C SEND D GET B BACK", 0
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
str_l_name:     .db "Your name", 0
str_l_intro:    .db "Start-up intro", 0
str_l_music:    .db "Music", 0
str_none:       .db "(none)", 0
str_set_help_name: .db "A EDIT  UP/DOWN PICK  B OK", 0
str_name_title: .db "YOUR NAME", 0
str_name_hint1: .db "Greets you when you switch on,", 0
str_name_hint2: .db "and answers Terminal log-ins.", 0
str_name_keys:  .db "A TYPE B DEL C a/A MENU CANCEL", 0
str_nm_bs:      .db "BS", 0
str_nm_ok:      .db "OK", 0
str_nm_sp:      .db "SP", 0
str_nm_small:   .db "ab", 0
str_nm_caps:    .db "AB", 0
str_morning:    .db "Good morning,", 0
str_afternoon:  .db "Good afternoon,", 0
str_evening:    .db "Good evening,", 0
str_months:     .db "JanFebMarAprMayJunJulAugSepOctNovDec"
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
str_test_help:  .db "A BATTERY RAM  C LINK  B BACK", 0
str_link_wait:  .db "Testing the link port...", 0
str_link_title: .db "LINK LOOPBACK", 0
str_link_data:  .db "Bytes back: ", 0
str_link_dtr:   .db "DTR line:   ", 0
str_link_rts:   .db "RTS line:   ", 0
str_link_ok:    .db "OK", 0
str_link_wrong: .db "WRONG", 0
str_link_none:  .db "NO REPLY", 0
str_link_bad:   .db "NOT FOLLOWING", 0
str_link_plug1: .db "Needs a loopback plug: TX-RX,", 0
str_link_plug2: .db "DTR-DTR in, RTS-RTS in. C again.", 0
str_buttons:    .db "Buttons held:", 0
str_touch:      .db "Touch:", 0
button_names:   .db "UP", 0, "DOWN", 0, "LEFT", 0, "RIGHT", 0, "MENU", 0, "PAUSE", 0
                .db "SOUND", 0, "A", 0, "B", 0, "C", 0, "POWER", 0, "D", 0

font8:  .incbin "font8.bin"
