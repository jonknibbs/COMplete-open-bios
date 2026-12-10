; Terminal: an app of the open BIOS (docs/apps.md). A text terminal on the link port for a
; Hayes modem: it dials with plain AT commands and shows what comes back, 32 x 18 characters
; with a few ANSI codes. Our own design. Kernel bank TERM_BANK at MMU3 (6000-7FFF), with the
; shell's bank 3 at MMU4 (menu.s helpers).
;
; The terminal lives on VRAM page 1 (C000), shown as it is while the keyboard is hidden. With
; the keyboard shown, page 0 is shown: the status bar, 11 terminal rows copied from page 1
; (the window, kept round the cursor), and the keyboard on the bottom four touch rows.

TM = $0310                      ; state, after the shell's SH bytes
TM_COL = TM + 0                 ; cursor column (0-32; 32: the next character wraps first)
TM_ROW = TM + 1                 ; cursor row (0-17)
TM_ATTR = TM + 2                ; 1: inverse (ESC [7m)
TM_ESC = TM + 3                 ; 0 text, 1 after ESC, 2 in ESC [, 3 after ESC 20-2F
TM_P1 = TM + 4                  ; ESC [ parameters
TM_P2 = TM + 5
TM_PN = TM + 6                  ;   which one digits go to (0 or 1; a third shifts them down)
TM_LINE = TM + 7                ; 0 link off, 1 modem in command mode, 2 online
TM_KEYS = TM + 8                ; 1: the keyboard is shown
TM_SHIFT = TM + 9               ; 1: the next key is shifted
TM_MC = TM + 10                 ; characters of "CONNECT" matched
TM_MN = TM + 11                 ; characters of "NO CARRIER" matched
TM_WIN = TM + 12                ; first terminal row in the keyboard view's window
TM_CURON = TM + 13              ; 1: the cursor is drawn
TM_BASE = TM + 14               ; high byte of the page tm_glyph draws on (A0, C0)
TM_DIRTY = TM + 15              ; 1: page 1 changed since the window was copied
TM_CURCOL = TM + 16             ; where the cursor is drawn, while TM_CURON
TM_CURROW = TM + 17
TM_SGR = TM + 18                ; ESC [ ... m: attribute of the parameters shifted out (FF none)
TM_LOGIN = TM + 19              ; 1: this call's log-in prompt has been answered
TM_LG = TM + 20                 ; characters of "login:", "name:", "user:" matched (3 bytes)
TM_LEN = $0220                  ; per row: columns written since it was cleared (18 bytes). The
                                ; cursor is drawn only past them: VRAM can't be read back, so
                                ; it can't be drawn over a character and taken away again

TM_TX = $02C0                   ; the link's rings (3D), in cart RAM (free while no cart runs)
TM_TX_SIZE = $20
TM_RX = $0240
TM_RX_SIZE = $80

TM_COLS = 32
TM_ROWS = 18
TM_WROWS = 11                   ; rows in the keyboard view's window
TM_X = 4                        ; pixel column of terminal column 0
TM_Y = 8                        ; pixel row of terminal row 0
TM_RATE = $21                   ; 3C: rate index 1 (about 2,400 baud), 8 bits, no parity, 1 stop

term:   call stop_refresh
        mov DMPL, #$E4
        clr r0
        mov TM_COL, r0
        mov TM_ROW, r0
        mov TM_ATTR, r0
        mov TM_ESC, r0
        mov TM_LINE, r0
        mov TM_KEYS, r0
        mov TM_SHIFT, r0
        mov TM_MC, r0
        mov TM_MN, r0
        mov TM_WIN, r0
        mov TM_CURON, r0
        mov TM_DIRTY, r0
        call svc_gfx_init       ; both pages cleared
        call tm_lens_clear
        call tm_frames
        movw rr12, #str_tm_hello
        call tm_type
        call tm_login_reset
        call name_len           ; with a name set (menu.s), say what log-ins will get
        br z, .anon
        movw rr2, #NAME         ; the name, 00-terminated, in the receive ring (not in use yet)
        movw rr12, #TM_RX
        mov r1, #NAME_SIZE
.nm:    mov r0, (rr2)+
        mov (rr12)+, r0
        dbnz r1, .nm
        clr r0
        mov @rr12, r0
        movw rr12, #str_tm_login_as
        call tm_type
        movw rr12, #TM_RX
        call tm_type
        movw rr12, #str_tm_crlf
        call tm_type
.anon:  call tm_cursor
        call svc_show1
.loop:  call tm_event
        cmp r0, #0
        br nz, .key
        call tm_poll
        br .loop
.key:   cmp r0, #$87            ; Menu: hang up and back to the apps
        jmp z, .quit
        cmp r0, #EV_POWER
        jmp z, .power
        cmp r0, #$8D            ; C: the keyboard
        jmp z, .keys
        mov r1, TM_LINE
        cmp r0, #$8B            ; A: dial, or Return
        br nz, .notA
        cmp r1, #0
        br nz, .ret
        call tm_dial
        br .loop
.ret:   mov r0, #$0D
        call tm_send
        br .loop
.notA:  cmp r1, #0              ; the rest only with the link on
        br z, .touch
        cmp r0, #$8C            ; B: delete
        br nz, .notB
        mov r0, #8
        call tm_send
        br .loop
.notB:  cmp r0, #$8E            ; D: hang up, or switch the link off
        br nz, .arrow
        call tm_hang_up
        br .loop
.arrow: cmp r0, #$83            ; the D-pad: ESC [ A-D
        br c, .touch
        cmp r0, #$87
        br nc, .loop
        push r0
        mov r0, #$1B
        call tm_send
        mov r0, #'['
        call tm_send
        pop r0
        sub r0, #$83            ; Up, Down, Left, Right: ANSI A, B, D, C
        clr r14
        mov r15, r0
        mov r0, tm_arrows(rr14)
        call tm_send
        jmp .loop
.touch: cmp r0, #0
        jmp z, .loop
        cmp r0, #$83
        jmp nc, .loop
        mov r1, TM_KEYS         ; a touch shows the keyboard, or types its key
        cmp r1, #0
        br z, .keys
        sub r0, #1 + 6 * 13     ; touch rows 6-9: keys 0-51
        jmp c, .keys            ; a touch on the text above them hides the keyboard
        call tm_key
        jmp .loop
.keys:  mov r0, TM_KEYS
        xor r0, #1
        mov TM_KEYS, r0
        call tm_view
        jmp .loop
.power: call tm_off
        bclr INPUT_FLAGS, #2
        call stop_refresh
        call svc_show0
        call svc_power_off
        jmp apps
.quit:  call tm_off
        bclr INPUT_FLAGS, #2
        call stop_refresh
        call svc_show0
        jmp apps

; r0 = the next event, 0 if none, without waiting (00BD bit 2) and without auto-repeat (bit
; 4; docs/apps.md); with the key click if it is set. 2F's wait halts with the UART interrupt
; masked and then puts IR0 back as it was (spec 6, 2F), which loses a transmit-empty request
; and stalls the link, so the loop polls instead. Only those two bits are changed: writing the
; whole byte, as next_event_with does, clears bit 3 (a scan is due) and no key is ever seen.
tm_event:
        push r1
        bset INPUT_FLAGS, #2
        bclr INPUT_FLAGS, #4
        call svc_get_event
        cmp r0, #0
        br z, .done
        cmp r0, #$8F
        br nc, .done
        mov r1, SET_CLICK
        cmp r1, #1
        br nz, .done
        call svc_click
.done:  pop r1
        ret

; ---------------------------------------------------------------- the link
; Switch the link on (3C, 3D with our rings) and dial: ATZ, half a second, ATD (the number
; doesn't matter to the emulator's modem; docs/apps.md).
tm_dial:
        mov r0, #TM_RATE
        call svc_uart_init
        mov r0, #$3F            ; transmit and receive on, both rings ours
        movw rr2, #TM_TX
        movw rr8, #TM_TX_SIZE
        movw rr4, #TM_RX
        movw rr10, #TM_RX_SIZE
        call svc_link_open
        clr r0
        mov TM_MC, r0
        mov TM_MN, r0
        call tm_login_reset
        mov r0, #1
        mov TM_LINE, r0
        call tm_status
        movw rr12, #str_tm_atz
        call tm_send_string
        mov r0, #100            ; about half a second (89: system ticks)
        call svc_wait_ticks
        movw rr12, #str_tm_dial
        jmp tm_send_string

; D: online, escape to command mode (a second of quiet, +++, quiet) and hang up; in command
; mode, switch the link off.
tm_hang_up:
        mov r0, TM_LINE
        cmp r0, #2
        br nz, tm_off
        call tm_poll
        mov r0, #200
        call svc_wait_ticks
        movw rr12, #str_tm_escape
        call tm_send_string
        mov r0, #250
        call svc_wait_ticks
        movw rr12, #str_tm_hang
        call tm_send_string
        mov r0, #1
        mov TM_LINE, r0
        jmp tm_status

; Hang up if online, then switch the link off (3D with nothing enabled) and its interrupt.
tm_off: mov r0, TM_LINE
        cmp r0, #0
        br z, .done
        cmp r0, #2
        br nz, .off
        call tm_hang_up
        mov r0, #100            ; let ATH go out
        call svc_wait_ticks
.off:   clr r0
        call svc_link_open
        mov r0, #$14            ; both rings back to the defaults (0180, 0188, 8 bytes: spec
        movw rr4, #RX_RING      ; 2.5), as a cart that keeps them expects; link stays off
        call svc_link_open
        clr r0                  ; 00B1 as at power-on: 3D ORs its flags into it (spec 6, 3D)
        mov LINK_FLAGS, r0
        mov URTC, #0
        mov IE0, #0
        clr r0
        mov TM_LINE, r0
        call tm_status
.done:  ret

; Send r0, waiting while the ring is full. Keeps every register.
tm_send:
        push r0
.try:   push r0
        call svc_link_send
        pop r0
        br nc, .done
        push r0
        mov r0, #1
        call svc_wait_ticks
        pop r0
        br .try
.done:  pop r0
        ret

; Send the zero-terminated string at rr12.
tm_send_string:
.next:  mov r0, (rr12)+
        cmp r0, #0
        br z, .done
        call tm_send
        br .next
.done:  ret

; Everything received so far onto the terminal, then the cursor, and the window if it shows.
tm_poll:
        mov r0, TM_LINE
        cmp r0, #0
        br z, .done
        call svc_uart_receive
        br c, .done
        call auto_off_reload    ; text arriving counts as use: auto-off mustn't cut a call
        push r0
        call tm_uncursor
        pop r0
.byte:  call tm_byte
        call svc_uart_receive
        br nc, .byte
        call tm_cursor
        call tm_window
.done:  ret

; ---------------------------------------------------------------- text and ANSI
; One received byte r0: CR, LF, BS, TAB, ESC [ ... (H f J K m A B C D), printable 20-7E;
; anything else is ignored. Also watches for the modem's CONNECT and NO CARRIER.
tm_byte:
        call tm_match
        mov r1, TM_ESC
        cmp r1, #0
        jmp nz, .esc
        cmp r0, #$1B
        br nz, .cr
        mov r1, #1
        mov TM_ESC, r1
        ret
.cr:    cmp r0, #$0D
        br nz, .lf
        clr r0
        mov TM_COL, r0
        ret
.lf:    cmp r0, #$0A
        jmp z, tm_newline
        cmp r0, #8
        br nz, .tab
        mov r0, TM_COL
        cmp r0, #0
        br z, .none
        dec r0
        mov TM_COL, r0
        ret
.tab:   cmp r0, #9
        br nz, .text
        mov r0, TM_COL
        or r0, #7
        inc r0
        cmp r0, #TM_COLS
        br c, .t
        mov r0, #TM_COLS - 1
.t:     mov TM_COL, r0
        ret
.text:  cmp r0, #$20
        br c, .none
        cmp r0, #$7F
        jmp c, tm_print
.none:  ret
.esc:   cmp r1, #3              ; ESC ( x and the like: x is swallowed
        br nz, .esc1
        clr r1
        br .end
.esc1:  cmp r1, #1
        br nz, .csi
        mov r1, #3
        cmp r0, #$20            ; 20-2F: one more byte follows
        br c, .notint
        cmp r0, #$30
        br c, .end
.notint:
        clr r1
        cmp r0, #'['
        br nz, .end
        clr r1
        mov TM_P1, r1
        mov TM_P2, r1
        mov TM_PN, r1
        mov r1, #$FF
        mov TM_SGR, r1
        mov r1, #2
.end:   mov TM_ESC, r1
        ret
.csi:   cmp r0, #'0'            ; a digit: into the current parameter
        br c, .notdig
        cmp r0, #'9' + 1
        br nc, .notdig
        sub r0, #'0'
        mov r1, TM_PN
        clr r14
        mov r15, r1
        mov r1, TM_P1(rr14)
        mov r3, #255            ; 255 at most: no wrap
        cmp r1, #25
        br nc, .param
        clr r2
        mov r3, r1
        mult rr2, #10
        add r3, r0
        br nc, .param
        mov r3, #255
.param: mov TM_P1(rr14), r3
.none2: ret
.notdig:
        cmp r0, #';'
        br nz, .final
        mov r1, TM_PN
        cmp r1, #0
        br nz, .shift
        inc r1
        mov TM_PN, r1
        ret
.shift: mov r0, TM_P1           ; a third parameter on: P1 goes, P2 moves down. What P1 meant
        call tm_sgr_of          ;   to ESC [ m is kept, in order
        cmp r0, #$FF
        br z, .keep
        mov TM_SGR, r0
.keep:  mov r0, TM_P2
        mov TM_P1, r0
        clr r0
        mov TM_P2, r0
        ret
.final: cmp r0, #$40            ; 20-3F (other parameter bytes): wait for the final one
        jmp c, .none
        clr r1
        mov TM_ESC, r1
        cmp r0, #'H'
        jmp z, tm_goto
        cmp r0, #'f'
        jmp z, tm_goto
        cmp r0, #'J'
        jmp z, tm_erase_screen
        cmp r0, #'K'
        jmp z, tm_erase_line
        cmp r0, #'m'
        jmp z, tm_sgr
        cmp r0, #'A'
        jmp c, .none
        cmp r0, #'E'
        jmp nc, .none
        jmp tm_move

; Count r0 towards "CONNECT" (online) and "NO CARRIER" (command mode). Keeps r0.
tm_match:
        push r0
        call tm_login
        movw rr2, #str_tm_connect
        mov r1, TM_MC
        call tm_step
        mov TM_MC, r1
        cmp r1, #$FF
        br nz, .nc
        clr r1
        mov TM_MC, r1
        call tm_login_reset     ; a new call: its log-in prompt not answered yet
        mov r1, #2
        call .line
.nc:    movw rr2, #str_tm_nocarrier
        mov r1, TM_MN
        call tm_step
        mov TM_MN, r1
        cmp r1, #$FF
        br nz, .done
        clr r1
        mov TM_MN, r1
        mov r1, #1
        call .line
.done:  pop r0
        ret
.line:  mov r2, TM_LINE         ; only while the link is on
        cmp r2, #0
        br z, .x
        mov TM_LINE, r1
        call tm_status
.x:     ret

; Online, count r0 towards a log-in prompt ("login:", "name:" or "user:", in any case). At a
; call's first one, send the stored name (menu.s, name_len) and Return. Keeps r0.
tm_login:
        push r0
        mov r1, TM_LINE
        cmp r1, #2
        br nz, .done
        mov r1, TM_LOGIN
        cmp r1, #0
        br nz, .done
        cmp r0, #'A'            ; capitals as small letters
        br c, .low
        cmp r0, #'Z' + 1
        br nc, .low
        or r0, #$20
.low:   movw rr2, #str_tm_login
        movw rr8, #TM_LG
        call .one
        movw rr2, #str_tm_name
        movw rr8, #TM_LG + 1
        call .one
        movw rr2, #str_tm_user
        movw rr8, #TM_LG + 2
        call .one
.done:  pop r0
        ret
.one:   mov r1, @rr8            ; pattern rr2, its count at rr8
        call tm_step
        cmp r1, #$FF
        br z, .hit
        mov @rr8, r1
        ret
.hit:   clr r1
        mov @rr8, r1
        mov r1, TM_LOGIN
        cmp r1, #0
        br nz, .x
        mov r1, #1
        mov TM_LOGIN, r1
        push r0
        call name_len
        mov r1, r0
        cmp r1, #0
        br z, .none
        movw rr2, #NAME
.ch:    mov r0, (rr2)+
        call tm_send
        dbnz r1, .ch
        mov r0, #$0D
        call tm_send
.none:  pop r0
.x:     ret

; Forget the log-in prompt: none answered, nothing matched.
tm_login_reset:
        push r0
        clr r0
        mov TM_LOGIN, r0
        mov TM_LG, r0
        mov TM_LG + 1, r0
        mov TM_LG + 2, r0
        pop r0
        ret

; r1 = the next count of pattern rr2 (zero-terminated) matched after byte r0, given count r1;
; FF when the pattern is complete.
tm_step:
        clr r4
        mov r5, r1
        addw rr4, rr2
        mov r3, @rr4
        cmp r0, r3
        br z, .hit
        clr r1                  ; a miss: maybe the pattern's first character again
        mov r3, @rr2
        cmp r0, r3
        br nz, .done
        mov r1, #1
.done:  ret
.hit:   inc r1
        mov r3, 1(rr4)
        cmp r3, #0
        br nz, .done
        mov r1, #$FF
        ret

; A printable character r0 at the cursor, which moves on (wrapping first if it is past the end).
tm_print:
        mov r1, TM_COL
        cmp r1, #TM_COLS
        br c, .put
        push r0
        clr r1
        mov TM_COL, r1
        call tm_newline
        pop r0
.put:   call tm_cell            ; r4, r5 = the cursor's pixel position
        mov r6, #INK
        mov r7, #PAPER
        mov r1, TM_ATTR
        cmp r1, #0
        br z, .draw
        mov r6, #PAPER
        mov r7, #INK
.draw:  mov r1, #$C0
        mov TM_BASE, r1
        call tm_glyph
        mov r1, TM_COL
        inc r1
        mov TM_COL, r1
        clr r14                 ; the row's length: at least up to here
        mov r0, TM_ROW
        mov r15, r0
        mov r0, TM_LEN(rr14)
        cmp r0, r1
        br nc, .long
        mov TM_LEN(rr14), r1
.long:  mov r1, #1
        mov TM_DIRTY, r1
        ret

; Down a row, scrolling the terminal up at the bottom.
tm_newline:
        mov r0, TM_ROW
        cmp r0, #TM_ROWS - 1
        br z, .scroll
        inc r0
        mov TM_ROW, r0
        ret
.scroll:
        mov DMVP, #$03          ; page 1 to page 1: rows 16-151 up to 8; safe, since the DMA
        clr r0                  ; copies each column from the top (spec 6, 20/5C)
        mov r1, #TM_Y + 8
        mov r2, #200
        mov r3, #(TM_ROWS - 1) * 8
        clr r4
        mov r5, #TM_Y
        call svc_copy_raw
        movw rr2, #TM_LEN       ; the lengths move up too
        mov r1, #TM_ROWS - 1
.len:   mov r0, 1(rr2)
        mov (rr2)+, r0
        dbnz r1, .len
        mov r0, #TM_ROWS - 1
        call tm_clear_row
        mov r0, #1
        mov TM_DIRTY, r0
        ret

; Clear terminal row r0 from column r1 to the end, on page 1.
tm_clear_cols:
        pushw rr8
        pushw rr10
        pushw rr12
        clr r8
        mov r9, r1
        mult rr8, #6
        mov r8, r9
        add r8, #TM_X
        clr r10
        mov r11, r0
        sll r11
        sll r11
        sll r11
        mov r9, r11
        add r9, #TM_Y
        mov r10, #TM_X + TM_COLS * 6
        sub r10, r8
        mov r11, #8
        clr r12
        mov r13, #1
        call fill_rect
        clr r14                 ; the row's length: no further than the column
        mov r15, r0
        mov r0, TM_LEN(rr14)
        cmp r0, r1
        br c, .short
        mov TM_LEN(rr14), r1
.short: mov r0, #1
        mov TM_DIRTY, r0
        popw rr12
        popw rr10
        popw rr8
        ret
tm_clear_row:
        clr r1
        jmp tm_clear_cols

; ESC [ row ; col H: 1-based, 0 or missing as 1.
tm_goto:
        mov r0, TM_P1
        call .dec
        cmp r0, #TM_ROWS
        br c, .r
        mov r0, #TM_ROWS - 1
.r:     mov TM_ROW, r0
        mov r0, TM_P2
        call .dec
        cmp r0, #TM_COLS
        br c, .c
        mov r0, #TM_COLS - 1
.c:     mov TM_COL, r0
        ret
.dec:   cmp r0, #0
        br z, .z
        dec r0
.z:     ret

; ESC [ 2 J: the whole terminal; ESC [ J: from the cursor to the end.
tm_erase_screen:
        mov r0, TM_P1
        cmp r0, #2
        br z, .all
        call tm_erase_line
        mov r0, TM_ROW
        br .below
.all:   clr r8                  ; rows 0-17 at once
        mov r9, #TM_Y
        mov r10, #200
        mov r11, #TM_ROWS * 8
        clr r12
        mov r13, #1
        call fill_rect
        call tm_lens_clear
        mov r0, #1
        mov TM_DIRTY, r0
        ret
.below: inc r0
        cmp r0, #TM_ROWS
        br nc, .done
        push r0
        call tm_clear_row
        pop r0
        br .below
.done:  ret

; ESC [ K: from the cursor to the end of its row.
tm_erase_line:
        mov r0, TM_ROW
        mov r1, TM_COL
        cmp r1, #TM_COLS
        br nc, .done
        jmp tm_clear_cols
.done:  ret

; ESC [ ... m: 7 inverse, 0 (or nothing) normal; other attributes ignored. Parameters act
; in order: those shifted out first (TM_SGR), then P1, then P2.
tm_sgr: mov r0, TM_SGR
        call .one
        mov r0, TM_P1
        call tm_sgr_of
        call .one
        mov r0, TM_PN
        cmp r0, #0
        br z, .done
        mov r0, TM_P2
        call tm_sgr_of
.one:   cmp r0, #$FF
        br z, .done
        mov TM_ATTR, r0
.done:  ret

; r0: an ESC [ m parameter -> r0 the attribute it sets (0 normal, 1 inverse), FF none.
tm_sgr_of:
        cmp r0, #0
        br z, .done
        cmp r0, #7
        mov r0, #1
        br z, .done
        mov r0, #$FF
.done:  ret

; ESC [ n A-D (r0): up, down, right, left n (at least 1), stopping at the edges.
tm_move:
        mov r1, TM_P1
        cmp r1, #0
        br nz, .n
        mov r1, #1
.n:     cmp r0, #'A'
        br nz, .down
        mov r2, TM_ROW
        sub r2, r1
        br nc, .row
        clr r2
.row:   mov TM_ROW, r2
        ret
.down:  cmp r0, #'B'
        br nz, .right
        mov r2, TM_ROW
        add r2, r1
        br c, .bottom
        cmp r2, #TM_ROWS
        br c, .row
.bottom:
        mov r2, #TM_ROWS - 1
        br .row
.right: cmp r0, #'C'
        br nz, .left
        mov r2, TM_COL
        add r2, r1
        br c, .end
        cmp r2, #TM_COLS
        br c, .col
.end:   mov r2, #TM_COLS - 1
        br .col
.left:  mov r2, TM_COL
        sub r2, r1
        br nc, .col
        clr r2
.col:   mov TM_COL, r2
        ret

; ---------------------------------------------------------------- drawing
; r4, r5 = the cursor cell's pixel position (column 32 draws at 31's place).
tm_cell:
        push r0
        mov r0, TM_COL
        cmp r0, #TM_COLS
        br c, .x
        mov r0, #TM_COLS - 1
.x:     mov r4, r0
        add r4, r0
        add r4, r0
        add r4, r4
        add r4, #TM_X
        mov r5, TM_ROW
        sll r5
        sll r5
        sll r5
        add r5, #TM_Y
        pop r0
        ret

; Every row's length 0.
tm_lens_clear:
        movw rr2, #TM_LEN
        mov r1, #TM_ROWS
        clr r0
.c:     mov (rr2)+, r0
        dbnz r1, .c
        ret

; The cursor: an underline glyph in the cursor's cell on page 1, if nothing is written there
; (TM_LEN); tm_uncursor blanks the cell again.
tm_cursor:
        mov r0, TM_CURON
        cmp r0, #0
        br nz, .done
        mov r1, TM_COL
        cmp r1, #TM_COLS
        br nc, .done
        clr r14
        mov r0, TM_ROW
        mov r15, r0
        mov r0, TM_LEN(rr14)
        cmp r1, r0
        br c, .done             ; over a character: no cursor
        mov TM_CURCOL, r1
        mov r0, TM_ROW
        mov TM_CURROW, r0
        mov r0, #1
        mov TM_CURON, r0
        mov r0, #'_'
        jmp tm_cursor_draw
.done:  ret
tm_uncursor:
        mov r0, TM_CURON
        cmp r0, #0
        br z, .done
        clr r0
        mov TM_CURON, r0
        mov r0, #' '
        jmp tm_cursor_draw
.done:  ret
; Character r0 in the cursor's drawn cell, normal colours, page 1.
tm_cursor_draw:
        mov r1, TM_CURCOL
        mov r4, r1
        add r4, r1
        add r4, r1
        add r4, r4
        add r4, #TM_X
        mov r5, TM_CURROW
        sll r5
        sll r5
        sll r5
        add r5, #TM_Y
        mov r6, #INK
        mov r7, #PAPER
        mov r1, #$C0
        mov TM_BASE, r1
        call tm_glyph
        mov r0, #1
        mov TM_DIRTY, r0
        ret

; Character r0 at pixel column r4, row r5 (a multiple of 4), ink r6, paper r7, on the page
; whose VRAM starts at TM_BASE:00 (A0 page 0, C0 page 1): 6 columns of our 8 x 8 font, as
; menu.s's draw_glyph. Keeps every register.
tm_glyph:
        pushw rr0
        pushw rr2
        pushw rr4
        pushw rr8
        pushw rr10
        pushw rr12
        sub r0, #$20            ; rr2: the glyph's rows
        cmp r0, #95
        br c, .in
        clr r0
.in:    clr r2
        mov r3, r0
        mult rr2, #8
        addw rr2, #font8
        clr r8                  ; rr8: its VRAM byte
        mov r9, r4
        mult rr8, #40
        mov r1, TM_BASE
        mov r10, r1
        clr r11
        addw rr8, rr10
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

; The string at rr12 from r4, r5 with tm_glyph; r4 moves past it.
tm_string:
        push r0
.next:  mov r0, (rr12)+
        cmp r0, #0
        br z, .done
        call tm_glyph
        add r4, #6
        br .next
.done:  pop r0
        ret

; Type the string at rr12 onto the terminal, as if it had been received.
tm_type:
.next:  mov r0, (rr12)+
        cmp r0, #0
        br z, .done
        pushw rr12
        call tm_byte
        popw rr12
        br .next
.done:  ret

; Both pages' status bar and help line.
tm_frames:
        clr r13
        call tm_frame
        mov r13, #1
; Page r13's status bar (y 0) and help line (y 152), with their text.
tm_frame:
        clr r8
        clr r9
        mov r10, #200
        mov r11, #8
        mov r12, #INK
        call fill_rect
        mov r9, #152
        call fill_rect
        mov r0, #$A0
        cmp r13, #0
        br z, .b
        mov r0, #$C0
.b:     mov TM_BASE, r0
        mov r6, #PAPER
        mov r7, #INK
        mov r4, #2
        clr r5
        movw rr12, #str_tm_title
        mov r0, TM_BASE         ; page 0 is shown only with the keyboard: how to hide it
        cmp r0, #$A0
        br nz, .t
        movw rr12, #str_tm_hide
.t:     call tm_string
        mov r4, #116
        movw rr12, #str_tm_off
        mov r0, TM_LINE
        cmp r0, #0
        br z, .s
        movw rr12, #str_tm_modem
        cmp r0, #1
        br z, .s
        movw rr12, #str_tm_online
.s:     call tm_string
        mov r4, #2
        mov r5, #152
        movw rr12, #str_tm_help_off
        mov r0, TM_LINE
        cmp r0, #0
        br z, .h
        movw rr12, #str_tm_help_modem
        cmp r0, #1
        br z, .h
        movw rr12, #str_tm_help_on
.h:     call tm_string
        ret

; The line state changed: both frames again, and the keyboard over page 0's help line.
tm_status:
        pushw rr12
        call tm_frames
        mov r0, TM_KEYS
        cmp r0, #0
        br z, .done
        call tm_keyboard
.done:  popw rr12
        ret

; Show the terminal (page 1) or the keyboard view (page 0) as TM_KEYS says.
tm_view:
        mov r0, TM_KEYS
        cmp r0, #0
        br nz, .keys
        jmp svc_show1
.keys:  clr r13
        call tm_frame
        call tm_keyboard
        mov r0, #1
        mov TM_DIRTY, r0
        call tm_window
        jmp svc_show0

; With the keyboard shown and page 1 changed: copy the 11 rows round the cursor to page 0.
tm_window:
        mov r0, TM_KEYS
        cmp r0, #0
        br z, .done
        mov r0, TM_DIRTY
        cmp r0, #0
        br z, .done
        clr r0
        mov TM_DIRTY, r0
        mov r0, TM_ROW          ; the window: the cursor's row in it, as low as it can be
        mov r1, TM_WIN
        cmp r0, r1
        br c, .up
        sub r0, #TM_WROWS - 1
        br c, .copy
        cmp r0, r1
        br c, .copy
        mov r1, r0
        br .copy
.up:    mov r1, r0
.copy:  mov TM_WIN, r1
        mov DMVP, #$01          ; page 1 to page 0
        clr r0
        sll r1
        sll r1
        sll r1
        add r1, #TM_Y
        mov r2, #200
        mov r3, #TM_WROWS * 8
        clr r4
        mov r5, #TM_Y
        call svc_copy_raw
.done:  ret

; ---------------------------------------------------------------- the keyboard
; Four rows of 13 keys on touch rows 6-9 of page 0. Specials: 01 shift, 08 delete, 0D return.
tm_keyboard:
        clr r8                  ; the gaps between keys in ink
        mov r9, #96
        mov r10, #200
        mov r11, #64
        mov r12, #INK
        clr r13
        call fill_rect
        mov r6, #INK
        mov r7, #1
        clr r1                  ; key
.key:   clr r2                  ; r2 = row, r3 = column
        mov r3, r1
.row:   cmp r3, #13
        br c, .cell
        sub r3, #13
        inc r2
        br .row
.cell:  clr r14
        mov r15, r3
        mov r0, tm_key_x(rr14)
        mov r8, r0
        inc r8
        addw rr14, #1
        mov r0, tm_key_x(rr14)
        mov r10, r0
        sub r10, r8
        mov r9, r2
        swap r9
        add r9, #97
        mov r11, #14
        mov r12, #1
        call box
        mov r4, r8              ; its label
        mov r5, r9
        add r5, #3
        call tm_key_code
        cmp r0, #$20
        br c, .special
        cmp r0, #' '
        br z, .special
        add r4, #4
        call draw_char
        br .next
.special:
        add r4, #1
        movw rr12, #str_tm_bs
        cmp r0, #8
        br z, .s
        movw rr12, #str_tm_rt
        cmp r0, #$0D
        br z, .s
        movw rr12, #str_tm_sp
        cmp r0, #' '
        br z, .s
        movw rr12, #str_tm_sh
        mov r0, TM_SHIFT
        cmp r0, #0
        br z, .s
        mov r6, #1              ; shift on: inverted
        mov r7, #INK
.s:     call draw_string
        mov r6, #INK
        mov r7, #1
.next:  inc r1
        cmp r1, #52
        jmp nz, .key
        ret

; r0 = key r1's code, shifted if shift is on.
tm_key_code:
        clr r14
        mov r15, r1
        mov r0, TM_SHIFT
        cmp r0, #0
        br nz, .sh
        mov r0, tm_keys(rr14)
        ret
.sh:    mov r0, tm_keys_shift(rr14)
        ret

; Key r0 (0-51) touched: shift toggles; any other key is sent (if the link is on) and ends
; the shift.
tm_key: mov r1, r0
        call tm_key_code
        cmp r0, #1
        br nz, .send
        mov r0, TM_SHIFT
        xor r0, #1
        mov TM_SHIFT, r0
        jmp tm_keyboard
.send:  mov r1, TM_LINE
        cmp r1, #0
        br z, .unshift
        call tm_send
.unshift:
        mov r0, TM_SHIFT
        cmp r0, #0
        br z, .done
        clr r0
        mov TM_SHIFT, r0
        jmp tm_keyboard
.done:  ret

tm_arrows:
        .db "ABDC"

; Each key column's left edge (13 columns of about 15.4 pixels, as the touch cells), and 200.
tm_key_x:
        .db 0, 15, 30, 46, 61, 76, 92, 107, 123, 138, 153, 169, 184, 200
tm_keys:
        .db "1234567890-=", 8
        .db "qwertyuiop@./"
        .db "asdfghjkl:", $3B, $27, $0D
        .db 1, "zxcvbnm,?!", " ", " "
tm_keys_shift:
        .db "!", $22, "#$%^&*()_+", 8
        .db "QWERTYUIOP[]", $5C
        .db "ASDFGHJKL<>|", $0D
        .db 1, "ZXCVBNM~`-", " ", " "

str_tm_title:   .db "TERMINAL", 0
str_tm_off:     .db "OFFLINE  ", 0
str_tm_modem:   .db "MODEM    ", 0
str_tm_online:  .db "ONLINE   ", 0
str_tm_hide:    .db "C/TAP: HIDE KEYS", 0
str_tm_help_off: .db "A DIAL  C/TAP KEYBOARD  MENU QUIT", 0
str_tm_help_on: .db "A RET B DEL C KEYBOARD D HANG UP ", 0
str_tm_help_modem: .db "A RET B DEL C KEYBOARD D LINE OFF", 0
str_tm_hello:   .db "Plug a modem into the link port", $0D, $0A, "and press A to dial.", $0D, $0A
                .db "Touch the screen or press C for", $0D, $0A, "the keyboard.", $0D, $0A, 0
str_tm_atz:     .db "ATZ", $0D, 0
str_tm_dial:    .db "ATDT0", $0D, 0
str_tm_escape:  .db "+++", 0
str_tm_hang:    .db "ATH", $0D, 0
str_tm_connect: .db "CONNECT", 0
str_tm_login:   .db "login:", 0
str_tm_name:    .db "name:", 0
str_tm_user:    .db "user:", 0
str_tm_login_as: .db "Log-in prompts get: ", 0
str_tm_crlf:    .db $0D, $0A, 0
str_tm_nocarrier: .db "NO CARRIER", 0
str_tm_bs:      .db "BS", 0
str_tm_rt:      .db "RT", 0
str_tm_sp:      .db "SP", 0
str_tm_sh:      .db "SH", 0
