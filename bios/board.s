; Board: an app of the open BIOS (docs/apps.md). A bulletin board over the modem: it dials as
; online scores do (online.s, whose link code it shares: it lives in the same kernel bank), says
; `BOARD 1`, shows the newest posts and sends a new one typed on the on-screen keyboard (keys.s).
; The service and its protocol are our own design (docs/apps.md, "Board"). Our own text and
; layout. Kernel bank BOARD_BANK at MMU3 (6000-7FFF), with the shell's bank 3 at MMU4.
;
; The console keeps no posts: a screen of four is drawn as its lines arrive, and scrolling asks
; the service again (`READ`). The line stays up from the first screen until the app is left.

BD = $0310                      ; state, in scores.s's SC bytes that online.s doesn't use
BD_FIRST = BD + 0               ; the post at the top of the list (0 = newest)
BD_TOTAL = BD + 1               ; posts the service holds
BD_LEN = BD + 2                 ; characters typed
BD_ROW = $031C                  ; text rows drawn for the post being read
BD_TEXT = $0330                 ; the post being typed: up to 56 characters, then 00
BD_MAX = 56
BD_PAGE = 4                     ; posts on a screen
BD_NOTE_Y = 132                 ; the list's status line
BD_START_KEY = 26               ; the keyboard's highlight starts on A

board:  call stop_refresh
        clr r0
        mov SC_LINK, r0
        mov SC_KEY, r0
        mov BD_FIRST, r0
        mov BD_TOTAL, r0
        mov BD_LEN, r0
        call bd_frame
        movw rr12, #str_on_help_wait
        call help
        movw rr12, #str_on_dialling
        call sc_note
        call sc_dial
        jmp c, .nomodem
        movw rr12, #str_bd_hello
        call sc_send_string
        call sc_reply           ; OK ...
        jmp c, .noserv
        cmp r0, #1
        jmp nz, .noserv
.list:  call bd_frame
.show:  call bd_show
        jmp c, .lost
.loop:  call sc_event
        cmp r0, #0
        br nz, .key
        mov r0, #1
        call svc_wait_ticks
        call sc_drain           ; nothing is asked: whatever comes is dropped
        br .loop
.key:   cmp r0, #$8B            ; A: write a post
        jmp z, .write
        cmp r0, #$83
        jmp z, .up
        cmp r0, #$84
        jmp z, .down
        cmp r0, #$85
        jmp z, .pgup
        cmp r0, #$86
        jmp z, .pgdn
        cmp r0, #$8C            ; B, Menu, Power: hang up and leave
        jmp z, .leave
        cmp r0, #$87
        jmp z, .leave
        cmp r0, #EV_POWER
        jmp z, .leave
        cmp r0, #$83
        br nc, .loop
        cmp r0, #9 * 13 + 1     ; a touch on the help line: write a post
        br c, .loop
.write: clr r0
        mov BD_LEN, r0
        mov BD_TEXT, r0
.again: call bd_compose         ; r0: 0 back to the list, 1 send, else the key that leaves
        cmp r0, #0
        jmp z, .list
        cmp r0, #1
        br nz, .leave
        call bd_post            ; carry: the line failed; else r0 = 1 posted, 2 refused
        br c, .lost
        cmp r0, #1
        br nz, .refused
        clr r0                  ; the list again, with the new post at the top
        mov BD_FIRST, r0
        jmp .list
.refused:
        call bd_refused         ; the text stays, to be changed
        cmp r0, #$87
        br z, .leave
        cmp r0, #EV_POWER
        br z, .leave
        br .again
.up:    mov r0, BD_FIRST
        cmp r0, #0
        jmp z, .loop
        dec r0
        br .setf
.down:  mov r0, BD_FIRST
        inc r0
        call bd_max
        cmp r1, r0
        jmp c, .loop
        br .setf
.pgup:  mov r0, BD_FIRST
        cmp r0, #BD_PAGE
        br nc, .p
        clr r0
        br .setf
.p:     sub r0, #BD_PAGE
        br .setf
.pgdn:  call bd_max
        mov r0, BD_FIRST
        add r0, #BD_PAGE
        cmp r1, r0
        br nc, .setf
        mov r0, r1
.setf:  mov r1, BD_FIRST        ; a new first post: ask again (the same one needs no asking)
        cmp r0, r1
        jmp z, .loop
        mov BD_FIRST, r0
        jmp .show
.leave: call sc_leave           ; hang up; r0 = the key
        br .exit
.nomodem:
        movw rr12, #str_on_no_modem
        br .fail
.noserv:
        movw rr12, #str_bd_no_service
        br .fail
.lost:  movw rr12, #str_on_lost
.fail:  call sc_fail            ; hangs up, shows it until B, Menu or Power
.exit:  cmp r0, #EV_POWER
        br nz, .apps
        call svc_power_off
.apps:  jmp apps_back

; The list's title bar and help line.
bd_frame:
        movw rr12, #str_bd_title
        call screen
        movw rr12, #str_bd_help
        jmp help

; r1 = the highest first post: the last screen is full when there are enough posts.
bd_max: mov r1, BD_TOTAL
        cmp r1, #BD_PAGE
        br c, .z
        sub r1, #BD_PAGE
        ret
.z:     clr r1
        ret

; The list's status line: the string at rr12.
bd_note:
        mov r5, #BD_NOTE_Y
        jmp sc_note_at

; ---------------------------------------------------------------- reading
; Ask for the posts from BD_FIRST on and draw them as they come: a card of three rows each, the
; name and date on a shaded band, then up to two rows of text. Carry set if the line failed.
bd_show:
        mov r8, #0              ; clear between the title and the help line
        mov r9, #16
        mov r10, #200
        mov r11, #128
        clr r12
        call box
        movw rr12, #str_on_loading
        call bd_note
        movw rr12, #str_bd_read
        call sc_send_string
        mov r0, BD_FIRST
        call sc_send_dec2
        mov r0, #$0D
        call sc_send
        clr r0
        mov SC_SHOWN, r0        ; posts begun
        mov BD_ROW, r0
.reply: movw rr4, #bd_answers
        call sc_reply_in
        br c, .done
        cmp r0, #3              ; P|name|date
        br z, .post
        cmp r0, #4              ; T|a row of text
        br z, .text
        cmp r0, #1              ; OK: more to come
        br z, .reply
        clr r0                  ; END|total (a bare END or an ERR has no total)
        movw rr12, #SC_LINE + 3
        mov r1, @rr12
        cmp r1, #'|'
        br nz, .k
        addw rr12, #1
        call bd_num
        cmp r0, #100
        br c, .k
        mov r0, #99
.k:     mov BD_TOTAL, r0
        mov r0, SC_SHOWN        ; no more than a screen is drawn
        cmp r0, #BD_PAGE + 1
        br c, .n
        mov r0, #BD_PAGE
.n:     mov SC_SHOWN, r0
        mov r1, BD_FIRST        ; the total is at least what is on screen
        add r1, r0
        mov r2, BD_TOTAL
        cmp r2, r1
        br nc, .t
        mov BD_TOTAL, r1
.t:     call bd_status
        clrc
.done:  ret
.post:  mov r0, SC_SHOWN
        cmp r0, #200
        br nc, .reply
        inc r0
        mov SC_SHOWN, r0
        clr r1
        mov BD_ROW, r1
        dec r0                  ; its place on the screen
        cmp r0, #BD_PAGE
        br nc, .reply
        call bd_header
        br .reply
.text:  mov r0, SC_SHOWN
        cmp r0, #0
        jmp z, .reply
        dec r0
        cmp r0, #BD_PAGE
        jmp nc, .reply
        mov r1, BD_ROW
        cmp r1, #2
        jmp nc, .reply
        call bd_row
        mov r1, BD_ROW
        inc r1
        mov BD_ROW, r1
        jmp .reply

; r5 = the pixel row of the card in place r0: 20 + 28 * r0.
bd_card_y:
        mov r5, #20
.l:     cmp r0, #0
        br z, .d
        add r5, #28
        dec r0
        br .l
.d:     ret

; Card r0's band: the name at the left, the date at the right, from SC_LINE (P|name|date).
bd_header:
        call bd_card_y
        mov r8, #0
        mov r9, r5
        mov r10, #200
        mov r11, #8
        mov r12, #1
        call box
        mov r6, #INK
        mov r7, #1
        mov r1, #1
        call sc_field
        mov r4, #4
        mov r3, #10
        call bd_text
        mov r1, #2
        call sc_field
        mov r4, #136
        mov r3, #10
        jmp bd_text

; Card r0's text row r1 (0, 1): SC_LINE after "T|".
bd_row: push r1
        call bd_card_y
        pop r1
        inc r1
        sll r1
        sll r1
        sll r1
        add r5, r1
        mov r6, #INK
        mov r7, #PAPER
        movw rr12, #SC_LINE + 2
        mov r4, #4
        mov r3, #32
        jmp bd_text

; Draw the characters at rr12 from r4, r5 (r6 ink, r7 paper), r3 at most, up to a 00 or '|';
; r4 moves on.
bd_text:
.c:     cmp r3, #0
        br z, .d
        mov r0, (rr12)+
        cmp r0, #0
        br z, .d
        cmp r0, #'|'
        br z, .d
        call draw_char
        add r4, #6
        dec r3
        br .c
.d:     ret

; r0 = the number written in up to two digits at rr12 (0 if none).
bd_num: clr r0
        mov r3, #2
.d:     mov r1, (rr12)+
        sub r1, #'0'
        cmp r1, #10
        br nc, .x
        mov r2, r0
        sll r0
        sll r0
        add r0, r2
        sll r0
        add r0, r1
        dbnz r3, .d
.x:     ret

; Draw r0 (0-99) as its digits (no leading zero) at r4, r5; r4 moves on.
bd_draw_num:
        cmp r0, #10
        br c, .one
        mov r1, #'0'
.t:     cmp r0, #10
        br c, .o
        sub r0, #10
        inc r1
        br .t
.o:     push r0
        mov r0, r1
        call draw_char
        add r4, #6
        pop r0
.one:   add r0, #'0'
        call draw_char
        add r4, #6
        ret

; "1-4 of 12", or that there are no posts.
bd_status:
        mov r8, #0
        mov r9, #BD_NOTE_Y
        mov r10, #200
        mov r11, #8
        clr r12
        call box
        mov r6, #INK
        mov r7, #PAPER
        mov r4, #20
        mov r5, #BD_NOTE_Y
        mov r0, SC_SHOWN
        cmp r0, #0
        br nz, .some
        movw rr12, #str_bd_empty
        jmp draw_string
.some:  mov r0, BD_FIRST
        inc r0
        call bd_draw_num
        mov r0, #'-'
        call draw_char
        add r4, #6
        mov r0, BD_FIRST
        mov r1, SC_SHOWN
        add r0, r1
        call bd_draw_num
        movw rr12, #str_bd_of
        call draw_string
        mov r0, BD_TOTAL
        jmp bd_draw_num

; ---------------------------------------------------------------- writing
; Type a post. r0 = how it ended: 0 back to the list (B), 1 send (RT, D), else the key that
; leaves the app (Menu, Power). Typing is kept in BD_TEXT, BD_LEN.
bd_compose:
        clr r0
        mov KB_SHIFT, r0
        mov r0, #BD_START_KEY
        mov KB_HI, r0
        call bd_cscreen
.loop:  call sc_event           ; polled: 2F's wait would stall the link (docs/apps.md)
        cmp r0, #0
        br nz, .key
        mov r0, #1
        call svc_wait_ticks
        call sc_drain
        br .loop
.key:   cmp r0, #$8C            ; B: back to the list
        br z, .back
        cmp r0, #$87            ; Menu, Power: leave
        br z, .out
        cmp r0, #EV_POWER
        br z, .out
        cmp r0, #$8B            ; A: the highlighted key
        br z, .press
        cmp r0, #$8D            ; C: delete
        br z, .del
        cmp r0, #$8E            ; D: send
        br z, .send
        cmp r0, #$83
        br c, .touch
        cmp r0, #$87
        br nc, .loop
        call bd_hi_move         ; the D-pad
        br .loop
.touch: sub r0, #1 + 6 * 13     ; touch rows 6-9: keys 0-51
        br c, .loop
        cmp r0, #52
        br nc, .loop
        br .kb
.press: mov r0, KB_HI
.kb:    call kb_press           ; r0 = its code, 0 for SH
        cmp r0, #0
        br z, .loop
        cmp r0, #$0D
        br z, .send
        cmp r0, #8
        br z, .del
        call bd_add
        br .loop
.del:   call bd_del
        br .loop
.send:  call bd_nonblank        ; nothing but spaces (or nothing) is not sent
        br z, .loop
        mov r0, #1
.out:   ret
.back:  clr r0
        ret

; The compose screen: title, who is posting, the text box, a hint and the keyboard.
bd_cscreen:
        movw rr12, #str_bd_new
        call screen
        mov r4, #4
        mov r5, #20
        movw rr12, #str_bd_as
        call draw_string
        call name_len
        br z, .anon
        movw rr12, #NAME
        mov r3, #NAME_SIZE
        call bd_text
        br .rest
.anon:  movw rr12, #str_bd_anon
        call draw_string
.rest:  mov r4, #4
        mov r5, #84
        movw rr12, #str_bd_chelp
        call draw_string
        call kb_draw
; The text box (28 characters a row, two rows) with its cursor, and the count in the title bar.
bd_ctext:
        mov r8, #0
        mov r9, #32
        mov r10, #200
        mov r11, #24
        mov r12, #1
        call box
        mov r6, #INK
        mov r7, #1
        mov r5, #36
        clr r2                  ; the column
        movw rr12, #BD_TEXT
        mov r1, BD_LEN
.c:     cmp r1, #0
        br z, .cur
        mov r0, (rr12)+
        call .put
        dec r1
        br .c
.cur:   mov r0, BD_LEN          ; the cursor, if there is room
        cmp r0, #BD_MAX
        br nc, .count
        mov r0, #'_'
        call .put
.count: mov r8, #150
        mov r9, #0
        mov r10, #50
        mov r11, #16
        mov r12, #INK
        call box
        mov r6, #PAPER
        mov r7, #INK
        mov r4, #158
        mov r5, #4
        mov r0, BD_LEN
        call bd_draw_num
        mov r0, #'/'
        call draw_char
        add r4, #6
        mov r0, #BD_MAX
        jmp bd_draw_num
.put:   mov r4, r2              ; x = 4 + 6 * column
        add r4, r2
        add r4, r2
        add r4, r4
        add r4, #4
        call draw_char
        inc r2
        cmp r2, #28
        br nz, .p
        clr r2
        add r5, #8
.p:     ret

; The D-pad (r0 = 83-86: Up, Down, Left, Right) moves the keyboard's highlight, wrapping.
bd_hi_move:
        mov r1, KB_HI
        cmp r0, #$85
        br z, .left
        cmp r0, #$86
        br z, .right
        cmp r0, #$83
        br z, .up
        add r1, #13             ; Down
        cmp r1, #52
        br c, .set
        sub r1, #52
        br .set
.up:    cmp r1, #13
        br nc, .u
        add r1, #52
.u:     sub r1, #13
        br .set
.left:  cmp r1, #0
        br nz, .l
        mov r1, #52
.l:     dec r1
        br .set
.right: inc r1
        cmp r1, #52
        br c, .set
        clr r1
.set:   mov r0, KB_HI           ; redraw only the key left and the key reached
        mov KB_HI, r1
        push r1
        mov r1, r0
        call kb_draw_key
        pop r1
        jmp kb_draw_key

; Add character r0 to the post, if there is room.
bd_add: mov r1, BD_LEN
        cmp r1, #BD_MAX
        br nc, .d
        clr r14
        mov r15, r1
        mov BD_TEXT(rr14), r0
        inc r15
        clr r0
        mov BD_TEXT(rr14), r0
        inc r1
        mov BD_LEN, r1
        jmp bd_ctext
.d:     ret

; Take the last character off.
bd_del: mov r1, BD_LEN
        cmp r1, #0
        br z, .d
        dec r1
        mov BD_LEN, r1
        clr r14
        mov r15, r1
        clr r0
        mov BD_TEXT(rr14), r0
        jmp bd_ctext
.d:     ret

; Z clear if the post has a character other than a space.
bd_nonblank:
        movw rr2, #BD_TEXT
        mov r1, BD_LEN
        cmp r1, #0
        br z, .no
.c:     mov r0, (rr2)+
        cmp r0, #' '
        br nz, .yes
        dbnz r1, .c
.no:    clr r0
        cmp r0, #0
        ret
.yes:   mov r0, #1
        cmp r0, #0
        ret

; Send the post (POST|name|text) and wait for the answer. Carry set if the line failed; else
; r0 = 1 if the service took it, 2 if it refused (its ERR line is in SC_LINE).
bd_post:
        movw rr12, #str_bd_posting
        mov r5, #68
        call sc_note_at
        call sc_drain
        movw rr12, #str_bd_post
        call sc_send_string
        call name_len
        br z, .anon
        movw rr12, #NAME
        mov r1, #NAME_SIZE
        mov r4, #2
        call sc_send_field
        br .sep
.anon:  movw rr12, #str_bd_anon
        call sc_send_string
.sep:   mov r0, #'|'
        call sc_send
        movw rr12, #BD_TEXT
        mov r1, #BD_MAX
        mov r4, #1              ; a '|' goes as '/', as the scores' fields do
        call sc_send_field
        mov r0, #$0D
        call sc_send
        movw rr4, #bd_post_answers
        call sc_reply_in
        br c, .done
        cmp r0, #1
        br z, .ok
        mov r0, #2
.ok:    clrc
.done:  ret

; The service refused the post: its reason (SC_LINE: ERR ...) on a screen of its own, until B,
; A, Menu or Power; r0 = which.
bd_refused:
        movw rr12, #str_bd_title
        call screen
        movw rr12, #str_on_help_back
        call help
        mov r4, #4
        mov r5, #40
        movw rr12, #str_bd_refused
        call draw_string
        mov r4, #4
        mov r5, #56
        movw rr12, #SC_LINE + 3
        mov r0, @rr12
        cmp r0, #0
        br z, .wait
        addw rr12, #1           ; past "ERR "
        mov r3, #32
        call bd_text
.wait:  call sc_event
        cmp r0, #0
        br nz, .key
        mov r0, #1
        call svc_wait_ticks
        call sc_drain
        br .wait
.key:   cmp r0, #$8C
        br z, .done
        cmp r0, #$8B
        br z, .done
        cmp r0, #$87
        br z, .done
        cmp r0, #EV_POWER
        br nz, .wait
.done:  ret

; The answers the Board listens for (online.s, sc_reply_in): 1 OK, 2 ERR, 3 a post's band, 4 a
; row of its text, 5 the end of the list.
bd_post_answers:                ; after a POST: only these
        .db "OK", 0, "ERR ", 0, 0
bd_answers:
        .db "OK", 0, "ERR ", 0, "P|", 0, "T|", 0, "END", 0, 0

str_bd_title:   .db "BOARD", 0
str_bd_help:    .db "A POST  U/D SCROLL  B HANG UP", 0
str_bd_new:     .db "NEW POST", 0
str_bd_as:      .db "Posting as ", 0
str_bd_anon:    .db "---", 0
str_bd_chelp:   .db "A KEY  C DEL  D SEND  B BACK", 0
str_bd_posting: .db "Posting...", 0
str_bd_refused: .db "The board refused your post:", 0
str_bd_empty:   .db "No posts yet - A to write one", 0
str_bd_of:      .db " of ", 0
str_bd_no_service: .db "No board service there", 0
str_bd_hello:   .db "BOARD 1", $0D, 0
str_bd_read:    .db "READ|", 0
str_bd_post:    .db "POST|", 0
