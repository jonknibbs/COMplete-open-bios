; Online scores: the High scores app's A (scores.s). Dials a Hayes modem on the link port, sends
; every listed score and Mines' top 5 to a score service, and shows the service's best of each
; game. The service and its line protocol are our own design (docs/apps.md, "Online scores").
; Same bank as scores.s. The link code is a small copy of the Terminal's (term.s), which lives
; in another app bank at the same addresses.

SC_LLEN = SC + 3                ; characters in SC_LINE
SC_ITEM = SC + 4                ; the game shown: a carts row, or SC_COUNT for Mines
SC_LINK = SC + 5                ; 0 off, 1 the link on (modem in command mode), 2 connected
SC_KEY = SC + 6                 ; the key that ended a wait (B, Menu, Power), 0 if none
SC_SHOWN = SC + 7               ; rows of the service's list drawn
SC_ANS = SC + 8                 ; sc_reply_in: the answers it is matching (word)
SC_LINE = $02E0                 ; a received line: at most 31 characters, then 00
SC_LINE_MAX = 31
SC_TX = $02C0                   ; the link's rings (3D), in cart RAM: as the Terminal's
SC_TX_SIZE = $20
SC_RX = $0240
SC_RX_SIZE = $80
SC_RATE = $21                   ; 3C's rate byte, as the Terminal
SC_SECOND = 200                 ; system ticks (89) in a second
SC_ROWS_MAX = 5                 ; rows of the service's list shown
SC_NOTE_Y = 124                 ; the status line

; Go online. r0 = how it ended: $87 Menu, EV_POWER Power, else back to the page.
sc_online:
        mov r1, SC_SEL          ; the game shown first: the selected cart's, or Mines
        mov r0, SC_PAGE
        cmp r0, #0
        br z, .first
        mov r1, SC_COUNT
.first: mov SC_ITEM, r1
        clr r0
        mov SC_LINK, r0
        movw rr12, #str_on_title
        call screen
        movw rr12, #str_on_help_wait
        call help
        movw rr12, #str_on_dialling
        call sc_note
        call sc_dial
        jmp c, .nomodem
        movw rr12, #str_on_hello
        call sc_send_string
        call sc_reply
        jmp c, .noserv
        cmp r0, #1              ; OK
        jmp nz, .noserv
        movw rr12, #str_on_sending
        call sc_note
        call sc_put_all
        jmp c, .lost
        movw rr12, #str_on_help
        call help
.show:  call sc_show
        jmp c, .lost
.loop:  call sc_event
        cmp r0, #0
        br nz, .key
        mov r0, #1
        call svc_wait_ticks
        call sc_drain           ; nothing is asked: whatever comes is dropped
        br .loop
.key:   cmp r0, #$83            ; Up / Down: the game before or after
        br z, .up
        cmp r0, #$84
        br z, .down
        cmp r0, #$8C            ; B, Menu, Power: hang up and leave
        br z, .leave
        cmp r0, #$87
        br z, .leave
        cmp r0, #EV_POWER
        br z, .leave
        br .loop
.up:    mov r0, SC_ITEM
        cmp r0, #0
        br z, .loop
        dec r0
        mov SC_ITEM, r0
        br .show
.down:  mov r0, SC_ITEM
        mov r1, SC_COUNT
        cmp r0, r1
        br z, .loop
        inc r0
        mov SC_ITEM, r0
        br .show
; Something failed (rr12: why), or a wait was ended by a key (SC_KEY).
.nomodem:
        movw rr12, #str_on_no_modem
        jmp sc_fail
.noserv:
        movw rr12, #str_on_no_service
        jmp sc_fail
.lost:  movw rr12, #str_on_lost
        jmp sc_fail
.leave: jmp sc_leave

; A call failed: hang up and show the message at rr12 until B, Menu or Power; r0 = which. If a
; key ended the wait (SC_KEY), it is hung up and left at once, with r0 = the key.
sc_fail:
        mov r0, SC_KEY
        cmp r0, #0
        br nz, sc_leave
        call sc_note
        call sc_off
        movw rr12, #str_on_help_back
        call help
.wait:  clr r0                  ; the link is off: 2F's wait is fine again
        call next_event_with
        cmp r0, #$8C
        br z, .back
        cmp r0, #$87
        br z, .back
        cmp r0, #EV_POWER
        br nz, .wait
.back:  ret

; Hang up and leave with r0 as it is.
sc_leave:
        push r0
        call sc_off
        pop r0
        ret

; The status line: the string at rr12. Keeps rr12.
sc_note:
        mov r5, #SC_NOTE_Y
; The same on the row at pixel row r5.
sc_note_at:
        pushw rr12
        mov r8, #0
        mov r9, r5
        mov r10, #200
        mov r11, #8
        clr r12
        call box
        popw rr12
        pushw rr12
        mov r4, #20
        mov r6, #INK
        mov r7, #PAPER
        call draw_string
        popw rr12
        ret

; r0 = the next event, 0 if none, without waiting: tm_event's way (term.s), for the same
; reason (2F's wait stalls the link).
sc_event:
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
        mov r1, MUS_STATE       ; the music armed: its click on SG2, under the notes (music.s);
        cmp r1, #1              ;   the sample (4E) would silence them
        br nz, .smp
        call mus_click
        br .done
.smp:   call svc_click
.done:  pop r1
        ret

; ---------------------------------------------------------------- the link
; Switch the link on and dial (ATZ, ATD: the number doesn't matter to the emulator's modem).
; Carry clear once CONNECT comes; set on NO ..., BUSY, ERROR, no answer in 30 seconds, or a
; key (SC_KEY).
sc_dial:
        mov r0, #SC_RATE
        call svc_uart_init
        mov r0, #$3F            ; transmit and receive on, both rings ours
        movw rr2, #SC_TX
        movw rr8, #SC_TX_SIZE
        movw rr4, #SC_RX
        movw rr10, #SC_RX_SIZE
        call svc_link_open
        mov r0, #1
        mov SC_LINK, r0
        movw rr12, #str_on_atz
        call sc_send_string
        mov r0, #SC_SECOND / 2
        call svc_wait_ticks
        call sc_drain           ; the echo and OK
        movw rr12, #str_on_dial
        call sc_send_string
        movw rr8, #30 * SC_SECOND ; in all: sc_line counts it down while nothing comes
.reply: call sc_line
        br c, .done
        movw rr12, #str_on_connect
        call sc_is
        br z, .on
        movw rr12, #str_on_no   ; NO CARRIER, NO DIALTONE, NO ANSWER
        call sc_is
        br z, .fail
        movw rr12, #str_on_busy
        call sc_is
        br z, .fail
        movw rr12, #str_on_error
        call sc_is
        br nz, .reply           ; the echo of ATD, and anything else
.fail:  setc
.done:  ret
.on:    mov r0, #2
        mov SC_LINK, r0
        clrc
        ret

; Leave the service and hang up, then switch the link off and put it back as a cart expects
; it (tm_off's way, term.s).
sc_off: mov r0, SC_LINK
        cmp r0, #0
        br z, .done
        cmp r0, #2
        br nz, .cmd
        movw rr12, #str_on_bye
        call sc_send_string
        mov r0, #SC_SECOND      ; a second of quiet, +++, quiet: command mode
        call svc_wait_ticks
        movw rr12, #str_on_escape
        call sc_send_string
        mov r0, #SC_SECOND * 5 / 4
        call svc_wait_ticks
.cmd:   movw rr12, #str_on_hang ; in command mode, or still dialling: its first byte stops it
        call sc_send_string
        mov r0, #SC_SECOND / 2  ; let ATH go out
        call svc_wait_ticks
        clr r0
        call svc_link_open
        mov r0, #$14            ; both rings back to the defaults (spec 2.5), link off
        movw rr4, #RX_RING
        call svc_link_open
        clr r0                  ; 00B1 as at power-on (spec 6, 3D)
        mov LINK_FLAGS, r0
        mov URTC, #0
        mov IE0, #0
        clr r0
        mov SC_LINK, r0
        bclr INPUT_FLAGS, #2
.done:  ret

; Send r0, waiting while the ring is full. Keeps every register.
sc_send:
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

; Send the zero-terminated string at rr12; rr12 moves past it.
sc_send_string:
.next:  mov r0, (rr12)+
        cmp r0, #0
        br z, .done
        call sc_send
        br .next
.done:  ret

; Send a field: r1 bytes at rr12 at most, up to a byte below r4 (2 for a name, which a 01 or
; 00 ends; 1 for a score text, which only a 00 ends). A '|' would split the field, so it goes
; as '/'; a control or 7F-FF byte goes as '?'.
sc_send_field:
        cmp r1, #0
        br z, .done
.next:  mov r0, (rr12)+
        cmp r0, r4
        br c, .done
        cmp r0, #'|'
        br nz, .ctl
        mov r0, #'/'
.ctl:   cmp r0, #' '
        br c, .q
        cmp r0, #$7F
        br c, .put
.q:     mov r0, #'?'
.put:   call sc_send
        dbnz r1, .next
.done:  ret

; Send r0 as two hex digits. Keeps r0.
sc_send_hex2:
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
.d:     jmp sc_send

; Drop whatever has been received.
sc_drain:
        call svc_uart_receive
        br nc, sc_drain
        ret

; Wait up to rr8 ticks for a line: into SC_LINE, ended by CR or LF, empty ones skipped, at
; most 31 characters kept, then 00. Carry set if none came in time, or B, Menu or Power was
; pressed (SC_KEY: which; else 0). Changes r0, r1, rr8, rr14.
sc_line:
        clr r0
        mov SC_LLEN, r0
        mov SC_KEY, r0
.wait:  call svc_uart_receive
        br c, .idle
        call auto_off_reload    ; a reply counts as use, as in the Terminal
        cmp r0, #$0D
        br z, .end
        cmp r0, #$0A
        br z, .end
        cmp r0, #' '            ; other control bytes: dropped
        br c, .wait
        mov r1, SC_LLEN
        cmp r1, #SC_LINE_MAX
        br nc, .wait
        clr r14
        mov r15, r1
        mov SC_LINE(rr14), r0
        inc r1
        mov SC_LLEN, r1
        br .wait
.end:   mov r1, SC_LLEN
        cmp r1, #0
        br z, .wait
        clr r14
        mov r15, r1
        clr r0
        mov SC_LINE(rr14), r0
        clr r0
        mov SC_LLEN, r0
        clrc
        ret
.idle:  call sc_event
        cmp r0, #$8C
        br z, .key
        cmp r0, #$87
        br z, .key
        cmp r0, #EV_POWER
        br z, .key
        mov r0, #1
        call svc_wait_ticks
        decw rr8
        cmpw rr8, #0
        br nz, .wait
        setc
        ret
.key:   mov SC_KEY, r0
        setc
        ret

; Z set if SC_LINE starts with the string at rr12. Keeps rr12; changes r0, r1.
sc_is:  pushw rr12
        pushw rr10
        movw rr10, #SC_LINE
.c:     mov r0, (rr12)+
        cmp r0, #0
        br z, .out              ; Z: all of it matched
        mov r1, (rr10)+
        cmp r0, r1
        br z, .c
.out:   popw rr10
        popw rr12
        ret

; Wait (10 seconds a line) for the service's answer, skipping lines it doesn't start: r0 = 1
; OK, 2 ERR, 3 ROW, 4 END. Carry set: none in time, or a key, or the line dropped. Keeps rr2.
sc_reply:
        movw rr4, #sc_answers
; The same with the answers at rr4: zero-terminated strings, ended by one more 00. r0 = the
; number of the one the line starts with (1 for the first). The Board has its own (board.s).
sc_reply_in:
        pushw rr2
        movw SC_ANS, rr4
.again: movw rr8, #10 * SC_SECOND
        call sc_line
        br c, .done
        movw rr12, SC_ANS
        mov r2, #1
.try:   call sc_is
        br z, .is
        inc r2
.skip:  mov r0, (rr12)+         ; on to the next answer
        cmp r0, #0
        br nz, .skip
        mov r0, @rr12
        cmp r0, #0
        br nz, .try
        movw rr12, #str_on_nocarrier
        call sc_is
        br nz, .again
        mov r0, #1              ; the modem is back in command mode: just ATH to hang up
        mov SC_LINK, r0
        setc
        br .done
.is:    mov r0, r2
        clrc
.done:  popw rr2
        ret

sc_answers:
        .db "OK", 0, "ERR ", 0, "ROW|", 0, "END", 0, 0

; ---------------------------------------------------------------- the protocol
; PUT every listed cart score (with the player's initials) and each of Mines' top 5. A score
; the service refuses (ERR) is skipped. Carry set if the line failed.
sc_put_all:
        clr r0
.cart:  mov r1, SC_COUNT
        cmp r0, r1
        br z, .mines
        push r0
        call sc_record
        call sc_score
        mov r0, SC_TEXT
        cmp r0, #0              ; no score text: nothing to send
        br z, .nextc
        movw rr12, #str_on_put
        call sc_send_string
        call sc_send_id
        mov r0, #'|'
        call sc_send
        movw rr12, #HS_INITIALS
        mov r1, #3
        mov r4, #2
        call sc_send_field
        mov r0, #'|'
        call sc_send
        movw rr12, #SC_TEXT
        mov r1, #9
        mov r4, #1
        call sc_send_field
        mov r0, #'|'
        call sc_send
        movw rr12, rr2
        addw rr12, #3
        mov r1, #12
        mov r4, #2
        call sc_send_field
        mov r0, #$0D
        call sc_send
        call sc_reply
        br c, .lost
.nextc: pop r0
        inc r0
        br .cart
.lost:  pop r0
        setc
        ret
.mines: movw rr2, #HS_MINES        ; rr2 walks the entries (r3 is half of it: no counter there)
.entry: mov r0, @rr2
        cmp r0, #0              ; an empty place: none after it
        br z, .done
        movw rr12, #str_on_put_mines
        call sc_send_string
        movw rr12, rr2
        mov r1, #3
        mov r4, #2
        call sc_send_field
        mov r0, #'|'
        call sc_send
        mov r0, 3(rr2)          ; the time: three digits
        add r0, #'0'
        call sc_send
        mov r0, 4(rr2)
        call sc_send_dec2
        movw rr12, #str_on_mines_end
        call sc_send_string
        call sc_reply
        br c, .fail
        addw rr2, #HS_MINES_SIZE
        cmpw rr2, #HS_MINES + HS_MINES_COUNT * HS_MINES_SIZE
        br nz, .entry
.done:  clrc
.fail:  ret

; Send r0 (0-99) as two decimal digits.
sc_send_dec2:
        mov r1, #'0'
.tens:  cmp r0, #10
        br c, .ones
        sub r0, #10
        inc r1
        br .tens
.ones:  push r0
        mov r0, r1
        call sc_send
        pop r0
        add r0, #'0'
        jmp sc_send

; Send the game id of the record at rr2: its first two bytes, in hex.
sc_send_id:
        mov r0, @rr2
        call sc_send_hex2
        mov r0, 1(rr2)
        jmp sc_send_hex2

; Ask for the service's list of game SC_ITEM and draw it: its name, then a row per ROW line
; (place, initials, score; a '<' on rows with the player's initials). Carry set if the line
; failed.
sc_show:
        mov r8, #0              ; clear between the title and the help line
        mov r9, #16
        mov r10, #200
        mov r11, #128
        clr r12
        call box
        mov r6, #INK
        mov r7, #PAPER
        mov r4, #20
        mov r5, #20
        mov r0, SC_ITEM
        mov r1, SC_COUNT
        cmp r0, r1
        br nz, .cart
        movw rr12, #str_on_mines
        call draw_string
        movw rr12, #str_on_get_mines
        call sc_send_string
        br .ask
.cart:  call sc_record
        movw rr12, rr2          ; the name, as on the carts' page
        addw rr12, #3
        mov r1, #12
.n:     mov r0, (rr12)+
        cmp r0, #2
        br c, .get
        call draw_char
        add r4, #6
        dbnz r1, .n
.get:   movw rr12, #str_on_get
        call sc_send_string
        call sc_send_id
        mov r0, #$0D
        call sc_send
.ask:   movw rr12, #str_on_loading
        call sc_note
        clr r0
        mov SC_SHOWN, r0
.reply: call sc_reply
        br c, .done
        cmp r0, #3
        br z, .row
        cmp r0, #1              ; OK before the rows: more to come
        br z, .reply
        movw rr12, #str_on_empty ; END (or ERR)
        mov r0, SC_SHOWN
        cmp r0, #0
        br z, .note
        movw rr12, #str_on_blank
.note:  call sc_note
        clrc
.done:  ret
.row:   mov r0, SC_SHOWN
        cmp r0, #SC_ROWS_MAX
        br nc, .reply
        call sc_draw_row
        mov r0, SC_SHOWN
        inc r0
        mov SC_SHOWN, r0
        br .reply

; Draw SC_LINE, "ROW|place|initials|score", as list row SC_SHOWN.
sc_draw_row:
        mov r5, SC_SHOWN        ; y = 36 + 16 * row
        swap r5
        add r5, #36
        mov r6, #INK
        mov r7, #PAPER
        mov r1, #1              ; the place, at x 20
        call sc_field
        mov r4, #20
        mov r3, #2
        call sc_draw_field
        mov r1, #2              ; the initials, at x 44
        call sc_field
        mov r4, #44
        mov r3, #3
        call sc_draw_field
        mov r1, #3              ; the score, right-aligned in 9 characters from x 88
        call sc_field
        mov r0, #9
        sub r0, r2
        mov r4, r0
        add r4, r0
        add r4, r0
        add r4, r4
        add r4, #88
        mov r3, #9
        call sc_draw_field
        mov r1, #2              ; '<' if the initials are the player's
        call sc_field
        cmp r2, #3
        br nz, .done
        movw rr10, #HS_INITIALS
        mov r1, #3
.c:     mov r0, (rr12)+
        mov r3, (rr10)+
        cmp r0, r3
        br nz, .done
        dbnz r1, .c
        mov r4, #154
        mov r0, #'<'
        call draw_char
.done:  ret

; rr12 = field r1 of SC_LINE ('|' between fields), r2 = its length (at most 9). Changes r0, r1.
sc_field:
        movw rr12, #SC_LINE
.skip:  cmp r1, #0
        br z, .at
.s:     mov r0, (rr12)+
        cmp r0, #0
        br z, .none
        cmp r0, #'|'
        br nz, .s
        dec r1
        br .skip
.none:  decw rr12               ; at the 00: an empty field
.at:    pushw rr12
        clr r2
.len:   mov r0, (rr12)+
        cmp r0, #0
        br z, .end
        cmp r0, #'|'
        br z, .end
        inc r2
        cmp r2, #9
        br nz, .len
.end:   popw rr12
        ret

; Draw r2 characters at rr12 (r3 at most) from r4, r5.
sc_draw_field:
        cmp r2, r3
        br c, .n
        mov r2, r3
.n:     cmp r2, #0
        br z, .done
.c:     mov r0, (rr12)+
        call draw_char
        add r4, #6
        dbnz r2, .c
.done:  ret

str_on_title:   .db "ONLINE SCORES", 0
str_on_help_wait: .db "B CANCEL", 0
str_on_help:    .db "U/D GAME  B HANG UP", 0
str_on_help_back: .db "B BACK", 0
str_on_dialling: .db "Dialling...", 0
str_on_sending: .db "Sending your scores...", 0
str_on_loading: .db "Loading...", 0
str_on_empty:   .db "No scores here yet", 0
str_on_blank:   .db 0
str_on_no_modem: .db "No answer from the modem", 0
str_on_no_service: .db "No score service there", 0
str_on_lost:    .db "The line dropped", 0
str_on_mines:   .db "Mines", 0
str_on_atz:     .db "ATZ", $0D, 0
str_on_dial:    .db "ATDT0", $0D, 0
str_on_escape:  .db "+++", 0
str_on_hang:    .db "ATH", $0D, 0
str_on_connect: .db "CONNECT", 0
str_on_no:      .db "NO ", 0
str_on_busy:    .db "BUSY", 0
str_on_error:   .db "ERROR", 0
str_on_nocarrier: .db "NO CARRIER", 0
str_on_hello:   .db "SCORES 1", $0D, 0
str_on_bye:     .db "BYE", $0D, 0
str_on_put:     .db "PUT|", 0
str_on_put_mines: .db "PUT|MINES|", 0
str_on_mines_end: .db "|Mines", $0D, 0
str_on_get:     .db "GET|", 0
str_on_get_mines: .db "GET|MINES", $0D, 0
