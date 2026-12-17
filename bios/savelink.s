; Saved games over the link port: send the selected save record, or all of them, to another
; console running this BIOS or to a PC (`obios saves`), and take them in. Our own design (plan
; section 6, item 3; docs/guide.md, "Saves over the link"). In kernel bank LINK_BANK at MMU3,
; called from the Saved games screen (menu.s, bank 3 at MMU4), whose routines it uses.
;
; The protocol, at 5,208 baud (3C rate index 0), no parity, one stop bit:
;   sender:   'S' 'V' '1' n            hello, n records to come (1-10); again every half second
;   receiver: ACK FF                   ready (again for a repeated hello, before any record)
;   sender:   'R' k data[64] sum       record k (0 to n-1); sum = k + the 64 bytes, mod 256
;   receiver: ACK k, or NAK k'         NAK (k' = the record it wants), or nothing in 2 seconds:
;                                      the sender sends it again, three tries in all
;   sender:   EOT                      after the last
;   receiver: ACK FE                   unanswered, the sender counts it done all the same
; An ACK always names what it answers, so a late one (to a hello sent twice) is not taken for
; another's.
; The sender sends its records oldest first. The receiver keeps each as a new save would be:
; it goes to the front, replacing the record with the same game id, else the first free one,
; else the last (the one a new game would push out). So the records arrive in the sender's
; order, in front of the receiver's others. A repeated record (an ACK lost) is acknowledged
; again but kept only once.

SL = $0330                      ; cart RAM, after the name editor's (menu.s); no cart is running
SL_N = SL + 0                   ; records to send or take
SL_K = SL + 1                   ; the next record's number
SL_TRY = SL + 2                 ; tries left for this record
SL_KEY = SL + 3                 ; the key that ended a wait (B, Menu, Power), 0 if none
SL_IDX = SL + 4                 ; the sender's record index now (9 down to 0)
SL_ON = SL + 5                  ; 1 while the link is on
SL_TX = $02C0                   ; the link's rings (3D), in cart RAM, as online.s's
SL_TX_SIZE = $20
SL_RX = $0240
SL_RX_SIZE = $80
SL_RATE = $20                   ; 3C: 5,208 baud, as the link test
SL_SECOND = 200                 ; system ticks in a second
SL_BUF = RECORD_SCRATCH         ; a record coming in (4C's scratch: no cart is running)
SL_NOTE_Y = 60
SL_ACK = $06                    ; each answer is ACK or NAK, then what it answers: a record's
SL_NAK = $15                    ;   number, or one of these
SL_TAG_HELLO = $FF
SL_TAG_EOT = $FE
SL_EOT = $04

; From the Saved games screen with r0 = the key: C ($8D), D ($8E), or A ($8B) after C. Out:
; r0 = 1 if only the help line changed (keep waiting), EV_POWER for Power, else 0 (redraw the
; Saved games screen).
saves_link:
        clr r1
        mov SL_ON, r1           ; the link is off (sl_off tests it)
        cmp r0, #$8E
        jmp z, sl_get
        cmp r0, #$8B
        br z, .all
        mov r1, SH_CONFIRM      ; C: ask which, or (C again) the selected one
        cmp r1, #2
        br z, .one
        mov r1, #2
        mov SH_CONFIRM, r1
        movw rr12, #str_sl_which
        call help
        mov r0, #1
        ret
.one:   clr r0
        br .go
.all:   mov r0, #1
.go:    clr r1
        mov SH_CONFIRM, r1
        jmp sl_send

; ---------------------------------------------------------------- sending
; r0 = 0: the selected record; 1: every used one.
sl_send:
        push r0
        call sl_screen_send
        pop r0
        cmp r0, #0
        br nz, .count
        mov r1, SH_SEL          ; one: the selected record, if it's used
        call sl_rec
        movw rr0, @rr2
        cmpw rr0, #0
        jmp z, .free
        mov r0, #1
        mov SL_N, r0
        mov r0, SH_SEL
        mov SL_IDX, r0
        br .hello
.count: clr r0                  ; all: how many are used, and the last used one
        mov SL_N, r0
        mov r1, #RECORD_COUNT - 1
.c:     call sl_rec
        movw rr4, @rr2
        cmpw rr4, #0
        br z, .cn
        mov r0, SL_N
        cmp r0, #0
        br nz, .c1
        mov SL_IDX, r1          ; the first found from the end: sent first
.c1:    inc r0
        mov SL_N, r0
.cn:    dec r1
        cmp r1, #$FF
        br nz, .c
        mov r0, SL_N
        cmp r0, #0
        jmp z, .none
.hello: call sl_on
        movw rr12, #str_sl_wait
        call sl_note
        mov r0, #60 * 2         ; a minute of hellos, a half second each
        mov SL_TRY, r0
.h:     call sl_drain
        mov r0, #'S'
        call sl_put
        mov r0, #'V'
        call sl_put
        mov r0, #'1'
        call sl_put
        mov r0, SL_N
        call sl_put
        movw rr8, #SL_SECOND / 2
        mov r6, #SL_TAG_HELLO
        call sl_answer
        br c, .hmiss
        cmp r0, #SL_ACK
        br z, .ack
.hmiss: mov r0, SL_KEY          ; none, or NAK: a try gone
        cmp r0, #0
        jmp nz, sl_end
        mov r0, SL_TRY
        dec r0
        mov SL_TRY, r0
        br nz, .h
        movw rr12, #str_sl_noanswer
        jmp sl_fail
.ack:   clr r0
        mov SL_K, r0
.rec:   call sl_progress_sent
        mov r0, #3
        mov SL_TRY, r0
.again: call sl_drain
        mov r1, SL_IDX
        call sl_rec             ; rr2: the record
        mov r0, #'R'
        call sl_put
        mov r0, SL_K
        mov r4, r0              ; r4: the sum
        call sl_put
        mov r5, #RECORD_SIZE
.b:     mov r0, (rr2)+
        add r4, r0
        call sl_put
        dbnz r5, .b
        mov r0, r4
        call sl_put
        movw rr8, #2 * SL_SECOND
        mov r6, SL_K
        call sl_answer
        br c, .miss
        cmp r0, #SL_ACK
        br z, .next
.miss:  mov r0, SL_KEY
        cmp r0, #0
        jmp nz, sl_end
        mov r0, SL_TRY
        dec r0
        mov SL_TRY, r0
        br nz, .again
        jmp sl_dropped
.next:  mov r0, SL_K
        inc r0
        mov SL_K, r0
        mov r1, SL_N
        cmp r0, r1
        br z, .eot
        mov r1, SL_IDX          ; the next used record towards the front
.prev:  dec r1
        call sl_rec
        movw rr4, @rr2
        cmpw rr4, #0
        br z, .prev
        mov SL_IDX, r1
        jmp .rec
.eot:   call sl_progress_sent
        mov r0, #3
        mov SL_TRY, r0
.e:     call sl_drain
        mov r0, #SL_EOT
        call sl_put
        movw rr8, #2 * SL_SECOND
        mov r6, #SL_TAG_EOT
        call sl_answer
        br c, .emiss
        cmp r0, #SL_ACK
        br z, .done
.emiss: mov r0, SL_KEY
        cmp r0, #0
        jmp nz, sl_end
        mov r0, SL_TRY
        dec r0
        mov SL_TRY, r0
        br nz, .e               ; no answer to the end: every record was acknowledged, so the
.done:                          ;   other side has them all (it may have gone on already)
        movw rr12, #str_sl_done
        jmp sl_finish
.free:  movw rr12, #str_sl_free
        jmp sl_fail
.none:  movw rr12, #str_sl_none
        jmp sl_fail

; Wait up to rr8 ticks for the answer to r6 (a record's number or a tag): r0 = ACK, or NAK
; (whatever it answers: a NAK only costs a try), carry clear. An ACK to anything else is late
; (an answer to a hello sent twice, say) and skipped, as is anything else. Carry set if none
; came, or a key (SL_KEY).
sl_answer:
.w:     call sl_byte
        br c, .done
        cmp r0, #SL_ACK
        br z, .ack
        cmp r0, #SL_NAK
        br nz, .w
        call sl_byte            ; its number
        br c, .done
        mov r0, #SL_NAK
        clrc
        ret
.ack:   call sl_byte
        br c, .done
        cmp r0, r6
        br nz, .w
        mov r0, #SL_ACK
        clrc
.done:  ret

; Send the answer r0 (ACK or NAK) to r1 (a record's number or a tag).
sl_reply:
        call sl_put
        mov r0, r1
        jmp sl_put

; "Sent k of n".
sl_progress_sent:
        movw rr12, #str_sl_sending
        jmp sl_progress

; ---------------------------------------------------------------- taking them in
sl_get:
        clr r0
        mov SH_CONFIRM, r0
        call sl_screen_get
        call sl_on
        movw rr12, #str_sl_wait
        call sl_note
        movw rr8, #60 * SL_SECOND
.s:     call sl_byte            ; the hello: 'S' 'V' '1' n
        jmp c, .nohello
.is_s:  cmp r0, #'S'
        br nz, .s
        call sl_byte
        jmp c, .nohello
        cmp r0, #'V'
        br nz, .is_s
        call sl_byte
        jmp c, .nohello
        cmp r0, #'1'
        br nz, .is_s
        call sl_byte
        jmp c, .nohello
        cmp r0, #0
        br z, .is_s
        cmp r0, #RECORD_COUNT + 1
        br nc, .is_s
        mov SL_N, r0
        clr r0
        mov SL_K, r0
        call sl_progress_got
        mov r0, #SL_ACK
        mov r1, #SL_TAG_HELLO
        call sl_reply
.rec:   mov r0, #10             ; bad or missing packets before giving up
        mov SL_TRY, r0
.wait:  movw rr8, #3 * SL_SECOND
.r:     call sl_byte            ; 'R', or EOT once all are in
        jmp c, .miss
        mov r1, SL_K
        mov r2, SL_N
        cmp r1, r2
        br nz, .r1
        cmp r0, #SL_EOT
        jmp z, .eot
.r1:    cmp r0, #'S'            ; the hello again before any record has come (our ACK was
        br nz, .r2              ;   lost, or the sender started again, maybe with another n): ACK
        mov r1, SL_K
        cmp r1, #0
        br nz, .r
        call sl_byte
        jmp c, .miss
        cmp r0, #'V'
        br nz, .r1
        call sl_byte
        jmp c, .miss
        cmp r0, #'1'
        br nz, .r1
        call sl_byte
        jmp c, .miss
        cmp r0, #0
        br z, .r1
        cmp r0, #RECORD_COUNT + 1
        br nc, .r1
        mov SL_N, r0
        call sl_progress_got
        mov r0, #SL_ACK
        mov r1, #SL_TAG_HELLO
        call sl_reply
        jmp .wait
.r2:    cmp r0, #'R'
        br nz, .r
        movw rr8, #SL_SECOND / 2 ; the packet's bytes come back to back
        call sl_byte
        br c, .bad
        mov r4, r0              ; r4: the sum; r5: its number
        mov r5, r0
        movw rr6, #SL_BUF
        mov r3, #RECORD_SIZE
.b:     call sl_byte
        br c, .bad
        mov (rr6)+, r0
        add r4, r0
        dbnz r3, .b
        call sl_byte
        br c, .bad
        cmp r0, r4
        br nz, .bad
        mov r0, SL_K
        cmp r5, r0
        br z, .new
        cmp r0, #0              ; the one before again (its ACK was lost): ACK, don't keep
        br z, .bad
        inc r5
        cmp r5, r0
        br nz, .bad
        br .ack
.new:   mov r1, SL_N            ; only records 0 to n-1
        cmp r0, r1
        br nc, .bad
        call sl_keep
        mov r0, SL_K
        inc r0
        mov SL_K, r0
        call sl_progress_got
.ack:   mov r1, SL_K            ; the one before SL_K: kept now, or again
        dec r1
        mov r0, #SL_ACK
        call sl_reply
        jmp .rec
.bad:   mov r0, SL_KEY
        cmp r0, #0
        jmp nz, sl_end
        movw rr8, #SL_SECOND / 10 ; let the rest of a broken packet go by
        call sl_quiet
        mov r0, #SL_NAK
        mov r1, SL_K
        call sl_reply
        br .try
.miss:  mov r0, SL_KEY
        cmp r0, #0
        jmp nz, sl_end
        mov r0, SL_K            ; all in and no EOT: they're kept all the same
        mov r1, SL_N
        cmp r0, r1
        br z, .done
.try:   mov r0, SL_TRY
        dec r0
        mov SL_TRY, r0
        jmp nz, .wait
        jmp sl_dropped
.eot:   mov r0, #SL_ACK
        mov r1, #SL_TAG_EOT
        call sl_reply
        mov r0, #SL_SECOND / 10 ; let the ACK go out
        call svc_wait_ticks
.done:  movw rr12, #str_sl_done
        jmp sl_finish
.nohello:
        mov r0, SL_KEY
        cmp r0, #0
        jmp nz, sl_end
        movw rr12, #str_sl_noanswer
        jmp sl_fail

; "Got k of n".
sl_progress_got:
        movw rr12, #str_sl_got_n
        jmp sl_progress

; Keep the record at SL_BUF as a new save would be (above). A record with game id 0000 (free)
; is not kept.
sl_keep:
        movw rr4, SL_BUF        ; its game id
        cmpw rr4, #0
        br z, .done
        clr r1                  ; r1: the record it replaces
.find:  call sl_rec
        movw rr6, @rr2
        cmpw rr6, rr4
        br z, .move
        inc r1
        cmp r1, #RECORD_COUNT
        br nz, .find
        clr r1
.free:  call sl_rec
        movw rr6, @rr2
        cmpw rr6, #0
        br z, .move
        cmp r1, #RECORD_COUNT - 1
        br z, .move
        inc r1
        br .free
.move:  cmp r1, #0              ; records 0 to r1-1 down one
        br z, .put
        dec r1
        call sl_rec             ; rr2: record r1-1, copied to r1, from the back
        movw rr6, rr2
        addw rr6, #RECORD_SIZE
        movw rr4, rr2
        call sl_copy
        br .move
.put:   movw rr4, #SL_BUF
        movw rr6, #RECORDS
        call sl_copy
.done:  ret

; Copy 64 bytes from rr4 to rr6. Changes r0, r3, rr4, rr6.
sl_copy:
        mov r3, #RECORD_SIZE
.c:     mov r0, (rr4)+
        mov (rr6)+, r0
        dbnz r3, .c
        ret

; rr2 = record r1's address. Keeps r1.
sl_rec: clr r2
        mov r3, r1
        mult rr2, #RECORD_SIZE
        addw rr2, #RECORDS
        ret

; ---------------------------------------------------------------- the link
; The link on with our rings. The music plays on (its RAM, 0208-022B, is not the link's).
sl_on:  mov r0, #SL_RATE
        call svc_uart_init
        mov r0, #$3F            ; transmit and receive on, both rings ours
        movw rr2, #SL_TX
        movw rr8, #SL_TX_SIZE
        movw rr4, #SL_RX
        movw rr10, #SL_RX_SIZE
        call svc_link_open
        mov r0, #1
        mov SL_ON, r0
        clr r0
        mov SL_KEY, r0
        ret

; The link off and put back as a cart expects it (sc_off's way, online.s).
sl_off: mov r0, SL_ON
        cmp r0, #0
        br z, .done
        mov r0, #SL_SECOND / 10 ; let the last bytes go out
        call svc_wait_ticks
        clr r0
        call svc_link_open
        mov r0, #$14            ; both rings back to the defaults (spec 2.5), link off
        movw rr4, #RX_RING
        call svc_link_open
        clr r0
        mov LINK_FLAGS, r0
        mov URTC, #0
        mov IE0, #0
        clr r0
        mov SL_ON, r0
        bclr INPUT_FLAGS, #2
.done:  ret

; Send r0, waiting while the ring is full. Keeps every register.
sl_put: pushw rr2
        pushw rr4
        pushw rr6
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
        popw rr6
        popw rr4
        popw rr2
        ret

; Drop whatever has come in.
sl_drain:
        call svc_uart_receive
        br nc, sl_drain
        ret

; Wait until nothing has come in for rr8 ticks, dropping what does. Changes r0, rr8, rr12, rr14.
sl_quiet:
        movw rr14, rr8
        movw rr12, #3 * SL_SECOND ; and at most about this long in all (bytes and ticks), for a
.w:     decw rr12               ;   line that never goes quiet
        cmpw rr12, #0
        br z, .done
        call svc_uart_receive
        br c, .tick
        movw rr8, rr14          ; a byte: count again
        br .w
.tick:  mov r0, #1
        call svc_wait_ticks
        decw rr8
        cmpw rr8, #0
        br nz, .w
.done:  ret

; r0 = the next byte, carry clear; waits up to rr8 ticks (counted down). Carry set if none
; came, or B, Menu or Power was pressed (SL_KEY: which). Changes rr8; keeps r1-r7.
sl_byte:
        pushw rr2
        pushw rr4
        pushw rr6
        push r1
        call .get
        pop r1
        popw rr6
        popw rr4
        popw rr2
        ret
.get:
.w:     call svc_uart_receive
        br c, .idle
        call auto_off_reload    ; the link counts as use
        clrc
        ret
.idle:  call sl_event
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
        br nz, .w
        setc
        ret
.key:   mov SL_KEY, r0
        setc
        ret

; r0 = the next event, 0 if none, without waiting (sc_event's way, online.s).
sl_event:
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

; ---------------------------------------------------------------- the screens
sl_screen_send:
        movw rr12, #str_sl_send_title
        br sl_screen
sl_screen_get:
        movw rr12, #str_sl_get_title
sl_screen:
        call screen
        movw rr12, #str_sl_help_wait
        call help
        ret

; The status line: the string at rr12; r4 ends past it.
sl_note:
        mov r5, #SL_NOTE_Y
; The same on pixel row r5.
sl_note_at:
        pushw rr12
        push r5
        mov r8, #0
        mov r9, r5
        mov r10, #200
        mov r11, #8
        clr r12
        call box
        pop r5
        popw rr12
        mov r4, #10
        mov r6, #INK
        mov r7, #PAPER
        jmp draw_string

; The status line: the string at rr12, then " k of n".
sl_progress:
        call sl_note
        add r4, #6
        mov r0, SL_K
        call draw_dec2
        movw rr12, #str_sl_of
        call draw_string
        mov r0, SL_N
        jmp draw_dec2

; The end, good or bad: the link off, the string at rr12 under the status line, then wait for
; A, B or Menu (r0 = 0) or Power (EV_POWER).
sl_dropped:
        movw rr12, #str_sl_dropped
sl_fail:
sl_finish:
        pushw rr12
        call sl_off
        popw rr12
        mov r5, #SL_NOTE_Y + 16
        call sl_note_at
        movw rr12, #str_sl_help_back
        call help
.wait:  clr r0
        call next_event_with
        cmp r0, #EV_POWER
        br z, .out
        cmp r0, #$8C
        br z, .back
        cmp r0, #$87
        br z, .back
        cmp r0, #$8B
        br nz, .wait
.back:  clr r0
.out:   ret

; Left with a key while waiting: Power powers off, B and Menu go back.
sl_end: call sl_off
        mov r0, SL_KEY
        cmp r0, #EV_POWER
        br z, .out
        clr r0
.out:   ret

str_sl_send_title: .db "SEND SAVES", 0
str_sl_get_title:  .db "GET SAVES", 0
str_sl_which:   .db "C THIS ONE  A ALL  B BACK", 0
str_sl_help_wait: .db "B CANCEL", 0
str_sl_help_back: .db "B BACK", 0
str_sl_wait:    .db "Waiting for the other side", 0
str_sl_noanswer: .db "No answer on the link", 0
str_sl_dropped: .db "The link dropped", 0
str_sl_free:    .db "That record is free", 0
str_sl_none:    .db "No saves to send", 0
str_sl_sending: .db "Sent", 0
str_sl_got_n:   .db "Got", 0
str_sl_of:      .db " of ", 0
str_sl_done:    .db "Done", 0
